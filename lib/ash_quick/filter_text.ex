defmodule AshQuick.FilterText do
  @moduledoc """
  What a page of your own does with a filter it keeps as text.

  A list keeps its filter in its link, as the `custom_filter` parameter.
  `AshQuick.LiveView.Components.FilterForm` hands a page the same text.
  This module reads that text for one reader, joins it with other filters,
  links to a list with it, and says what it does. The text stays opaque: do
  not read inside it, and store it as it is.

      iex> alias AshQuick.FilterText
      iex> {:ok, open} = FilterText.narrow(nil, :status, :equals, "open")
      iex> {:ok, large} = FilterText.narrow(nil, :total, :gte, 100)
      iex> {:ok, both} = FilterText.all([open, large])
      iex> {:ok, ^both} = FilterText.narrow(open, :total, :gte, 100)
      iex> FilterText.list_path("/orders", open) ==
      ...>   "/orders?" <> URI.encode_query(custom_filter: open)
      true

  ## Reading a filter for one reader

  A kept filter can be opened by a reader who did not write it. `query/4`
  and `summary/1` check the text as a list checks a link, for the reader in
  `scope`:

    * a row is used only when its field is one a list would offer: a field
      `filterable` names, or with no `filterable`, every field of the
      resource's own that a filter can take;
    * a row on a field that a field policy hides from the reader is left
      out;
    * a row no filter form could have written is left out;
    * a row with no value yet filters by nothing, so it is left out too.
      Is Empty and Is Not Empty take no value and are complete.

  `query/4` says when rows were left out, so the page can decide what to
  show, and `summary/1` draws a note then. The rows `query/4` reads filter
  a field of a related record inside `exists`, so the related resource's
  read policies apply to that row.

  ## The parts

    * `query/4` filters an `Ash.Query` by the text.
    * `list_path/2` is the link to a list page that opens with the filter.
    * `all/1` joins several filters, so a record must match every one.
    * `narrow/4` adds one row to a filter.
    * `summary/1` is a function component that says what the filter does.
  """
  use Phoenix.Component

  alias AshQuick.LiveView.CellFilter
  alias AshQuick.LiveView.Components.FilterChips
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.FilterField
  alias AshQuick.LiveView.ListFilterGuard
  alias AshQuick.LiveView.LocalDatetime
  alias AshQuick.LiveView.MapFilter
  alias AshQuick.LiveView.URLParams

  @typedoc """
  A filter as text: what a list keeps in its link as `custom_filter`, and
  what `AshQuick.LiveView.Components.FilterForm` hands to `on_apply`.
  """
  @type t :: String.t()

  @typedoc """
  Why text was refused: `:invalid` for text that is no filter, and
  `:too_large` for a filter with more rows, values or nesting than a list
  reads.
  """
  @type reason :: :invalid | :too_large

  @typedoc """
  A field as `filterable:` names it: `:status`, or `{:customer, :name}` for
  a field of a related record.
  """
  @type field :: atom() | {atom(), atom()}

  # A map row's key operators are left out: `narrow/4` adds no row inside a
  # map.
  @operators (CustomFilter.operators() -- MapFilter.key_operators())
             |> Enum.map(&String.to_atom/1)

  @doc """
  Filters `query` by the filter in `text`, for the reader in `scope`.

  `query` is an `Ash.Query` or a resource. The filter is added to the
  query's own, so a query your page already narrowed stays narrowed. The
  result is one of:

    * `{:ok, query}` — every row of the filter is in the query. `nil` or
      `""` as `text` is no filter, and gives the query back as it was. So
      does a filter that holds no row.
    * `{:dropped, query}` — some rows were left out. Either this reader
      may not filter by them, or they have no value yet, such as Status
      equals nothing. The query holds the rows that stayed. When none
      stayed, it is not narrowed at all, so decide whether your page
      should show its records.
    * `{:error, reason}` — the text is not a filter a list reads.

  A timestamp row compared with On Day reads its day in the time zone of
  `scope`, `AshQuick.Scope.timezone/1`.

  The query is not run here. Read it with the same `scope`. A row's value
  is not checked against its field's type. A value the type cannot take
  matches nothing or makes the read fail with an invalid query, so read
  with `Ash.read/2` when the text can come from a link.

  ## Options

    * `:filterable` — the fields a row may name, as a list page's
      `filterable:` names them. `nil`, the default, is every field of the
      resource's own that a filter can take. A name that the filter cannot
      offer is left out, with no error.
    * `:action` — the name of the read action whose field policies say what
      the reader sees. The default is the query's action, or the primary
      read.

  ## Example

      case AshQuick.FilterText.query(MyApp.Shop.Order, folder.filter, scope) do
        {:ok, query} -> Ash.read(query, scope: scope)
        {:dropped, _query} -> {:error, :filter_rows_left_out}
        {:error, reason} -> {:error, reason}
      end
  """
  @spec query(Ash.Query.t() | Ash.Resource.t(), t() | nil, term(), keyword()) ::
          {:ok, Ash.Query.t()} | {:dropped, Ash.Query.t()} | {:error, reason()}
  def query(query, text, scope, opts \\ []) do
    opts = Keyword.validate!(opts, filterable: nil, action: nil)
    query = Ash.Query.new(query)
    action = read_action(query.resource, opts[:action]) || query.action

    case read(text, query.resource, opts[:filterable], action, scope) do
      {:ok, filter, dropped?} ->
        query = ListFilterGuard.filter_query(query, filter, opts[:filterable], scope)
        {if(dropped?, do: :dropped, else: :ok), query}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  The path of a list page that opens filtered by `text`: `path` with the
  filter as its `custom_filter` parameter. `nil` or `""` gives `path` back.

  The list checks the filter for its own reader when it opens, as it checks
  any link.

      iex> AshQuick.FilterText.list_path("/orders", nil)
      "/orders"
  """
  @spec list_path(String.t(), t() | nil) :: String.t()
  def list_path(path, text) when text in [nil, ""], do: path
  def list_path(path, text) when is_binary(text), do: URLParams.filtered_path(path, text)

  @doc """
  One filter that keeps a record only when every filter in `texts` keeps
  it: the filters joined with "and". A `nil` or `""` among them adds
  nothing. A row with no value yet stays in the joined filter, so
  `query/4` still answers `:dropped` for it.

  The result is `{:ok, text}`, or `{:ok, nil}` when no filter was given. It
  is `{:error, :invalid}` when one of them is not a filter, and
  `{:error, :too_large}` when the joined filter is larger than a list
  reads.

      iex> AshQuick.FilterText.all([nil, ""])
      {:ok, nil}

      iex> AshQuick.FilterText.all(["not a filter"])
      {:error, :invalid}
  """
  @spec all([t() | nil]) :: {:ok, t() | nil} | {:error, reason()}
  def all(texts) when is_list(texts) do
    texts
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.reduce_while({:ok, []}, fn text, {:ok, filters} ->
      case decode(text) do
        {:ok, filter} -> {:cont, {:ok, [filter | filters]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, filters} -> filters |> Enum.reverse() |> CustomFilter.all_of() |> encode()
      error -> error
    end
  end

  @doc """
  `text` with one more row: the records it keeps, less those the row does
  not match. With `nil` as `text`, the row is the whole filter. A row the
  filter already holds at its top is not added twice. A row of `text` with
  no value yet stays in it.

  `field` is named as `filterable:` names it. `operator` is one of:

    * `:equals`, `:not_equals`, `:gt`, `:gte`, `:lt`, `:lte`;
    * `:contains`, `:not_contains`, `:starts_with`, `:ends_with`, on text;
    * `:in`, any of a list of values, and `:not_in`, none of them;
    * `:has_any`, for a field that holds a list;
    * `:on`, a timestamp on the day a `Date` names;
    * `:is_nil` and `:is_not_nil`, which take no value.

  `value` is text, a number, a boolean, an atom, a `Decimal`, a `Date` or a
  `DateTime`, and a list of them for `:in`, `:not_in` and `:has_any`. A
  row on a relationship alone, a record row, takes `:in` or `:not_in` with
  the records' primary keys. Through belongs_to hops only, as `:customer`
  or `{:order, :customer}`, it also takes `:equals` or `:not_equals` with
  one primary key, which filter as `:in` or `:not_in` with that key alone.

  The row is not checked against a resource here. `query/4` checks it when
  the filter is read, and leaves it out when the reader may not filter by
  its field. An operator or a value outside the ones above raises
  `ArgumentError`. So does a value that filters by nothing, for an
  operator that needs one: `nil`, `""`, or a list with no value in it. A
  row inside a map field cannot be added.

  The result is `{:ok, text}`, or `{:error, reason}` as `all/1` gives it.

      iex> {:ok, text} = AshQuick.FilterText.narrow(nil, {:customer, :name}, :contains, "Lee")
      iex> AshQuick.FilterText.narrow(text, {:customer, :name}, :contains, "Lee")
      {:ok, text}
  """
  @spec narrow(t() | nil, field(), atom(), term()) :: {:ok, t()} | {:error, reason()}
  def narrow(text, field, operator, value \\ nil) do
    row = row(field, operator, value)

    with {:ok, filter} <- decode_optional(text) do
      filter |> with_row(row) |> encode()
    end
  end

  # `and_also/2` takes a filter of only unfinished rows as no filter. They
  # are kept here, so `query/4` still answers `:dropped` for the new text.
  defp with_row(nil, row), do: CustomFilter.and_also(nil, row)

  defp with_row(filter, row) do
    if CustomFilter.applied?(filter) or not CustomFilter.unapplied_rows?(filter),
      do: CustomFilter.and_also(filter, row),
      else: CustomFilter.all_of([filter, CustomFilter.and_also(nil, row)])
  end

  @doc """
  Says what the filter in `filter` does, as a list's chips say it: one
  badge for each row, such as "Status = Open", with the labels and the
  value formats of the reader in `scope`. A group of several rows is one
  badge, "All of 3 conditions".

      <AshQuick.FilterText.summary
        filter={@folder.filter}
        resource={MyApp.Shop.Order}
        scope={@scope}
      />

  The filter is checked for the reader as `query/4` checks it, so a row on
  a field that the reader may not see is not shown, and neither is a row
  with no value yet. When `query/4` would answer `:dropped`, a note after
  the badges says "Parts of this filter are left out.", in an element with
  the `data-filter-left-out` attribute. The note is drawn alone when no
  row is left. Nothing is drawn for `nil`, for text that is not a filter,
  or for a filter that holds no row.

  A row that picks related records names them. They are read here, through
  the related resource's lookup action, with `scope`.

  ## Attributes

    * `filter` — required. The filter as text, or `nil`.
    * `resource` — required. The resource the filter is over.
    * `scope` — required. The reader's scope.
    * `filterable` and `action` — as the options of `query/4`.
    * `labels` — a map from a field's name, as text, to the label shown
      for it. A field not in the map shows its own label.

  Any other attribute, such as `id` or `class`, goes on the element that
  holds the badges.
  """
  attr :filter, :string, required: true
  attr :resource, :atom, required: true
  attr :scope, :any, required: true
  attr :filterable, :list, default: nil
  attr :action, :atom, default: nil
  attr :labels, :map, default: %{}
  attr :rest, :global

  def summary(assigns) do
    %{filter: text, resource: resource, filterable: filterable, scope: scope} = assigns

    {checked, left_out?} =
      case read(text, resource, filterable, read_action(resource, assigns.action), scope) do
        {:ok, filter, dropped?} -> {filter, dropped?}
        {:error, _reason} -> {nil, false}
      end

    assigns = assign(assigns, checked: checked, left_out?: left_out?)

    ~H"""
    <FilterChips.filter_summary
      filter={@checked}
      left_out?={@left_out?}
      resource={@resource}
      filterable={@filterable}
      labels={@labels}
      scope={@scope}
      {@rest}
    />
    """
  end

  defp read(text, _resource, _filterable, _action, _scope) when text in [nil, ""],
    do: {:ok, nil, false}

  defp read(text, resource, filterable, action, scope) when is_binary(text) do
    case ListFilterGuard.read_text(text, resource, filterable, action, scope) do
      {filter, refused?} -> {:ok, filter, refused? or unfinished?(filter)}
      :too_large -> {:error, :too_large}
      :error -> {:error, :invalid}
    end
  end

  # The list skips a row with no value yet and says nothing, since someone
  # is still typing it. A kept filter is finished text, so here such a row is
  # one left out.
  defp unfinished?(nil), do: false
  defp unfinished?(%CustomFilter{} = filter), do: CustomFilter.unapplied_rows?(filter)

  defp read_action(_resource, nil), do: nil

  defp read_action(resource, name) when is_atom(name) do
    case Ash.Resource.Info.action(resource, name) do
      %{type: :read} = action ->
        action

      _ ->
        raise ArgumentError, "#{inspect(resource)} has no read action named #{inspect(name)}"
    end
  end

  defp decode_optional(text) when text in [nil, ""], do: {:ok, nil}
  defp decode_optional(text), do: decode(text)

  defp decode(text) when is_binary(text) do
    case CustomFilter.decode(text) do
      {:ok, filter} -> {:ok, filter}
      :too_large -> {:error, :too_large}
      :error -> {:error, :invalid}
    end
  end

  defp encode(nil), do: {:ok, nil}

  defp encode(%CustomFilter{} = filter) do
    if CustomFilter.within_bounds?(filter),
      do: {:ok, CustomFilter.to_string!(filter)},
      else: {:error, :too_large}
  end

  defp row(field, operator, value) do
    unless operator in @operators do
      raise ArgumentError,
            "expected the operator to be one of #{inspect(@operators)}, got: #{inspect(operator)}"
    end

    row =
      CustomFilter.new_leaf(%{field_name: field_name(field), operator: Atom.to_string(operator)})

    row = %CustomFilter{row | value: held(value)}

    cond do
      not CustomFilter.readable?(row) ->
        raise ArgumentError, "#{inspect(operator)} cannot take the value #{inspect(value)}"

      not CustomFilter.applied?(row) ->
        raise ArgumentError, "#{inspect(operator)} needs a value, got: #{inspect(value)}"

      true ->
        row
    end
  end

  defp field_name(field) when is_atom(field) and not is_nil(field), do: FilterField.name(field)

  defp field_name({relationship, field} = spec) when is_atom(relationship) and is_atom(field),
    do: FilterField.name(spec)

  defp field_name(field),
    do: raise(ArgumentError, "expected a field as `filterable:` names it, got: #{inspect(field)}")

  defp held(nil), do: ""
  defp held(values) when is_list(values), do: Enum.map(values, &held_one/1)
  defp held(value), do: held_one(value)

  defp held_one(%DateTime{} = value), do: LocalDatetime.instant(value)
  defp held_one(value) when is_float(value), do: Float.to_string(value)

  defp held_one(value) do
    case CellFilter.text(value) do
      nil -> raise ArgumentError, "a filter row cannot hold the value #{inspect(value)}"
      text -> text
    end
  end
end
