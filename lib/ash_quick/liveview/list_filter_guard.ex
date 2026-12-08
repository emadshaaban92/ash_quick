defmodule AshQuick.LiveView.ListFilterGuard do
  @moduledoc false
  # Drops the parts of a custom filter the list refuses before its read, lists
  # the fields a filter may name, and filters a query by what is left.
  import Phoenix.LiveView, only: [put_flash: 3]
  use Gettext, backend: AshQuick.Gettext

  alias AshQuick.LiveView.Components.FilterForm
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.FilterField
  alias AshQuick.LiveView.LocalDatetime
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.QuickView.Options

  # The message names no field, because the value can be the wrong part.
  def refused_filter_message,
    do: gettext("That filter couldn't be applied to this list, so it was ignored.")

  @doc """
  What a filter past the bounds a list reads one in is answered with where
  the visitor built it, in the form or a cell's menu: what to do about it.
  A link past them gets `refused_filter_message/0`, as any refused link.
  """
  def too_large_message,
    do:
      gettext(
        "That filter is too large to apply. Remove some conditions or values and try again."
      )

  def listed_fields(resource, options), do: by_name(resource, options.list_filterable)

  defp by_name(resource, filterable),
    do: resource |> CustomFilter.filterable_fields(filterable) |> Map.new(&{&1.name, &1})

  defp emptiness_rows(filter),
    do:
      filter
      |> CustomFilter.leaves()
      |> Enum.filter(&(CustomFilter.value_shape(&1.operator) == :none))

  # Drops rows from a link's filter that the form would never write, and tells
  # the visitor. The URL is corrected with the rest of `:params`. A row is
  # dropped when:
  #
  #   * its field is hidden from the actor by a field policy on every record.
  #     Ash would read it as `nil` and the list would come back empty;
  #   * it is Is Empty or Is Not Empty on a field hidden on only some records;
  #   * it is On Day with a value that is not a day, or the zone does not load;
  #   * it is Has Any Of on a field that is not a list, which Postgres refuses;
  #   * its field is not offered by the list (see `filterable:`). A related
  #     field such as `"brand.name"` must be named in `filterable:`. Ash's
  #     filter input reads a relationship's name as one to filter through, so
  #     a link could otherwise reach any related field;
  #   * its operator is not offered by the form, or its value has the wrong
  #     shape (`CustomFilter.readable?/1`);
  #   * it has a key path on a field that is not a map, or none on a map.
  #
  # A root left with no rows means no filter.
  #
  # A filter over the size limits was already dropped when the URL was read
  # (`CustomFilter.within_bounds?/1`). The visitor is told here.
  def drop_refused_rows(
        socket,
        %URLParams{custom_filter_refused?: true} = params,
        _action,
        _options
      ),
      do: {put_flash(socket, :error, refused_filter_message()), params}

  def drop_refused_rows(socket, %URLParams{custom_filter: nil} = params, _action, _options),
    do: {socket, params}

  def drop_refused_rows(socket, %URLParams{custom_filter: filter} = params, action, options) do
    scope = socket.assigns[:scope]

    case drop_refused(filter, options.resource, options.list_filterable, action, scope) do
      {_filter, false} ->
        {socket, params}

      {filter, true} ->
        {put_flash(socket, :error, refused_filter_message()),
         %URLParams{params | custom_filter: filter}}
    end
  end

  @doc """
  `filter` without the rows `drop_refused_rows/4` drops, and whether any
  was dropped. `filterable` is as the form takes it.
  """
  def drop_refused(filter, resource, filterable, action, scope) do
    by_name = by_name(resource, filterable)

    names = CustomFilter.field_names(filter)
    hidden = hidden_fields(names, by_name, action, scope) ++ unoffered_fields(names, by_name)

    partly_hidden =
      case filter |> emptiness_rows() |> Enum.map(& &1.field_name) |> Enum.uniq() do
        [] -> []
        names -> hidden_fields(names, by_name, action, scope, filter_is: false)
      end

    # A group whose rows were all removed filters by nothing and is not refused.
    refused? = &(not CustomFilter.group?(&1) and refused_row?(&1, partly_hidden, by_name, scope))

    case {hidden, filter |> CustomFilter.leaves() |> Enum.filter(refused?)} do
      {[], []} ->
        {filter, false}

      _ ->
        filter =
          filter
          |> CustomFilter.reject_fields(hidden)
          |> CustomFilter.reject_rows(refused?)
          |> unless_emptied()

        {filter, true}
    end
  end

  @doc """
  The filter `text` holds, as a link carries it, checked by
  `drop_refused/5`: `{filter, refused?}`, or as `CustomFilter.decode/1`
  refuses text a list reads no filter from, `:too_large` or `:error`.
  Without `action`, field policies are asked of the primary read.
  """
  def read_text(text, resource, filterable, action, scope) do
    case CustomFilter.decode(text) do
      {:ok, filter} ->
        action = action || Ash.Resource.Info.primary_action(resource, :read)
        drop_refused(filter, resource, filterable, action, scope)

      no_filter ->
        no_filter
    end
  end

  @doc """
  `query` filtered by `filter`, which `drop_refused/5` has checked against
  the same `filterable`. On Day reads its date in the zone of `scope`.
  """
  def filter_query(query, nil, _filterable, _scope), do: query

  def filter_query(query, %CustomFilter{} = filter, filterable, scope) do
    case CustomFilter.build_ash_filter(filter,
           fields: by_name(query.resource, filterable),
           timezone: AshQuick.Scope.timezone(scope)
         ) do
      nil -> query
      ash_filter -> Ash.Query.filter_input(query, ash_filter)
    end
  end

  # A root left with no rows means no filter, in the URL too.
  defp unless_emptied(%CustomFilter{children: []}), do: nil
  defp unless_emptied(filter), do: filter

  # The fields the filter offers this visitor, by name: the ones in
  # `filterable:`, or every field the form supports, without those hidden by
  # field policies.
  def offered_fields(socket, action, %Options{} = options) do
    options.resource
    |> CustomFilter.offered_fields(options.list_filterable, action, socket.assigns[:scope])
    |> Enum.map(& &1.spec)
  end

  defp unoffered_fields(names, by_name), do: Enum.reject(names, &Map.has_key?(by_name, &1))

  # Whether `row` is refused for its operator, its value or its key path.
  defp refused_row?(row, partly_hidden, by_name, scope) do
    case CustomFilter.readable?(row) and fits?(row, by_name) and
           CustomFilter.value_shape(row.operator) do
      false -> true
      :none -> row.field_name in partly_hidden
      :day -> unreadable_day?(row, scope)
      :list -> row.operator == "has_any" and not list_row?(row, by_name)
      _ -> false
    end
  end

  # A row must have a key path exactly when its field is a map, and any other
  # field must use an operator the form offers for it.
  defp fits?(%CustomFilter{field_name: name} = row, by_name) do
    case by_name[name] do
      nil -> true
      field -> CustomFilter.fits?(row, field) and offered_operator?(row, field)
    end
  end

  # Ash's filter input accepts any operator on any field, so a link could ask
  # `Active > Yes`. A row is limited to the operators its field has in the form,
  # plus Any Of on a field compared by Equals and None Of on one compared by
  # Not Equal. Record rows and map rows are checked by `CustomFilter.fits?/2`
  # and `CustomFilter.readable?/1`.
  defp offered_operator?(%CustomFilter{path: path}, _field) when is_list(path), do: true
  defp offered_operator?(_row, %FilterField{record?: true}), do: true

  defp offered_operator?(%CustomFilter{operator: operator}, %FilterField{field: field}) do
    operators = FilterForm.offered_operators(field)

    operator in operators or (operator == "in" and "equals" in operators) or
      (operator == "not_in" and "not_equals" in operators)
  end

  # Whether a row names a list field.
  defp list_row?(%CustomFilter{field_name: name} = row, by_name) do
    case by_name[name] do
      %{field: %{type: {:array, _type}}} -> true
      nil -> true
      _field -> not CustomFilter.applied?(row)
    end
  end

  # A row without a value filters by nothing and is not refused.
  defp unreadable_day?(%CustomFilter{value: value} = row, scope) do
    CustomFilter.applied?(row) and
      LocalDatetime.day_range(value, AshQuick.Scope.timezone(scope)) == :error
  end

  # The names in `names` that the actor may not see: on every record, or with
  # `filter_is: false` on some.
  def hidden_fields(names, by_name, action, scope, opts \\ []) do
    named = Enum.filter(names, &(is_binary(&1) and Map.has_key?(by_name, &1)))

    visible =
      named
      |> Enum.map(&by_name[&1])
      |> CustomFilter.visible(action, scope, opts)
      |> MapSet.new(& &1.name)

    Enum.reject(named, &MapSet.member?(visible, &1))
  end
end
