defmodule AshQuick.LiveView.ListRead do
  @moduledoc false
  # The list's read: which rows, their order and page, with the table's fields
  # loaded. The first read of a page is retried without a custom filter that
  # raised.
  require Ash.Query
  require Logger
  import Phoenix.LiveView, only: [put_flash: 3]
  import Phoenix.Component, only: [assign: 3]
  use Gettext, backend: AshQuick.Gettext

  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.DetailsUtils
  alias AshQuick.LiveView.ListFilterGuard
  alias AshQuick.LiveView.SavedFilters
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.Utils
  alias AshQuick.LiveView.QuickView.Options

  # Timed as `[:ash_quick, :list, :read]`, including building the query.
  def load_data!(socket, %URLParams{} = params, %Options{} = options) do
    limit = params.limit
    offset = get_offset(params.page, limit)

    AshQuick.Telemetry.span(
      [:list, :read],
      %{
        quick_view: Map.get(socket, :view),
        resource: options.resource,
        action: socket.assigns.ash_action.name,
        scope: socket.assigns[:scope],
        page_number: params.page || 1,
        limit: limit,
        search?: params.search not in [nil, ""],
        custom_filter?: params.custom_filter != nil
      },
      fn ->
        page =
          socket
          |> list_query(params, options)
          |> Ash.Query.page(
            limit: limit,
            offset: offset,
            count: countable?(socket.assigns.ash_action)
          )
          |> Ash.read!()

        {page, %{rows: rows(page)}, %{}}
      end
    )
  end

  defp rows(%{results: results}) when is_list(results), do: length(results)
  defp rows(results) when is_list(results), do: length(results)

  def list_query(socket, %URLParams{} = params, %Options{} = options) do
    socket
    |> read_query(params, options)
    |> Utils.load_fields(options.list_fields, strict?: true)
    |> Ash.Query.load(options.load ++ options.list_load, strict?: true)
    # Each row's checkbox is named by the display label. A label that cannot be
    # loaded is skipped, and the checkbox is named by id.
    |> Utils.load_display_label()
    |> then(
      &Ash.Query.load(
        &1,
        DetailsUtils.related_hint_load(options.resource, options.list_fields, &1.tenant)
      )
    )
    |> maybe_load_active(options.resource)
  end

  # The list's query with search, filters and sort, loading nothing.
  def read_query(socket, %URLParams{} = params, %Options{} = options) do
    options.resource
    |> Ash.Query.for_read(
      socket.assigns.ash_action.name,
      Utils.lookup_input(options.resource, params.search),
      scope: socket.assigns.scope
    )
    |> maybe_apply_base_filter(options.base_filter)
    |> maybe_apply_filters(options.filters, params.selected_filters)
    |> ListFilterGuard.filter_query(
      params.custom_filter,
      options.list_filterable,
      socket.assigns.scope
    )
    |> SavedFilters.apply(socket.assigns)
    |> apply_sort(params, options)
  end

  # Counts unless the action declares `countable false`. Then the list pages
  # without a total.
  defp countable?(%{pagination: %{countable: countable}}), do: countable != false
  defp countable?(_action), do: false

  defp maybe_apply_base_filter(query, nil), do: query
  defp maybe_apply_base_filter(query, base_filter), do: Ash.Query.filter(query, ^base_filter)

  defp maybe_apply_filters(query, _, []), do: query

  defp maybe_apply_filters(query, filters, [filter_name | rest]) do
    case Enum.find(filters, &(&1["name"] == filter_name)) do
      %{"expression" => expression} -> Ash.Query.filter(query, ^expression)
      _ -> query
    end
    |> maybe_apply_filters(filters, rest)
  end

  # A custom filter comes from the visitor and can still fail in the data layer,
  # for example a hand-written link with a value the field's type cannot cast.
  # `FilterForm` checks typed values, but it cannot know everything the data
  # layer refuses.
  #
  # So a read that raises with a filter is tried once more without it. If that
  # works, the filter is dropped from the params with a flash. If it raises too,
  # the error stands, because the host's own `base_filter`, `filters` and
  # `sort_by` should fail loudly.
  #
  # `ash_error?/1` lets an error from outside the read keep raising.
  #
  # The flash can be wrong when a read fails once and works on the retry, so the
  # error is logged first.
  #
  # The page is given to `keep_live/4` as `:initial`, so this is the render's
  # only read.
  #
  # A ticked saved filter is the reader's text too, and which filter failed
  # is not known. So a read that raises with saved filters ticked is tried
  # without them, then with them and without the custom filter, then without
  # both. The first read that works decides what is dropped, so a custom
  # filter that fails does not untick saved filters that work.
  def initial_read(socket, %URLParams{} = params, %Options{} = options) do
    {socket, params, load_data!(socket, params, options)}
  rescue
    error ->
      cond do
        not Ash.Error.ash_error?(error) ->
          reraise error, __STACKTRACE__

        SavedFilters.ticked?(socket.assigns) ->
          retry_without_saved_filters(socket, params, options, error, __STACKTRACE__)

        params.custom_filter != nil ->
          retry_without_filter(socket, params, options, error)

        true ->
          reraise error, __STACKTRACE__
      end
  end

  defp retry_without_saved_filters(socket, params, options, error, stacktrace) do
    timed_out? = timed_out?(error)
    {unticked, unticked_params} = SavedFilters.untick_all(socket, params, timed_out?)

    case try_read(unticked, unticked_params, options) do
      {:ok, data} ->
        # As for a custom filter: the filters' values are redacted, and each
        # message is cut to its start and to one line.
        values = SavedFilters.ticked_values(socket.assigns)

        Logger.warning("""
        AshQuick is re-reading #{inspect(options.resource)} without the saved \
        filters the URL ticked, because the read raised with them.

        Errors:

        #{Enum.map_join(inner_errors(error), "\n", &raised_at(&1, values))}\
        """)

        {unticked, unticked_params, data}

      :raised when params.custom_filter != nil ->
        try do
          retry_without_filter(socket, params, options, error)
        rescue
          again ->
            if Ash.Error.ash_error?(again),
              do: without_both(unticked, unticked_params, options, error, timed_out?),
              else: reraise(again, __STACKTRACE__)
        end

      :raised ->
        reraise error, stacktrace
    end
  end

  # Both went, so the reader is told of both. The custom filter's flash alone
  # would leave the unticked saved filters unexplained.
  defp without_both(unticked, unticked_params, options, error, timed_out?) do
    {socket, params, data} = retry_without_filter(unticked, unticked_params, options, error)
    custom = Phoenix.Flash.get(socket.assigns.flash, :error)

    {put_flash(socket, :error, SavedFilters.failed_message(timed_out?) <> " " <> custom), params,
     data}
  end

  defp try_read(socket, params, options) do
    {:ok, load_data!(socket, params, options)}
  rescue
    error ->
      if Ash.Error.ash_error?(error), do: :raised, else: reraise(error, __STACKTRACE__)
  end

  defp retry_without_filter(socket, %URLParams{} = params, %Options{} = options, error) do
    # The log never holds the filter's values: they are redacted from the
    # messages. Only the start of each message is kept, because the rest can
    # inspect the whole query and the actor. Field names come from the URL, so
    # they are inspected, and each message is cut to one line: a newline in one
    # would forge a log line.
    values = CustomFilter.values(params.custom_filter)
    timed_out? = timed_out?(error)

    told =
      if timed_out?,
        do: "The visitor will be told the read took too long.",
        else:
          "The visitor will be told the filter was refused, whether or not that is what this error means."

    Logger.warning("""
    AshQuick is re-reading #{inspect(options.resource)} without the custom \
    filter the URL carried, which raised. #{told}

    Filtered fields: #{Enum.map_join(CustomFilter.field_names(params.custom_filter), ", ", &inspect/1)}
    Errors:

    #{Enum.map_join(inner_errors(error), "\n", &raised_at(&1, values))}\
    """)

    if timed_out? do
      # The read timed out. The list is read without the filter, the visitor is
      # told, and the filter form opens with the filter in it.
      held = params.custom_filter
      params = %URLParams{params | custom_filter: nil, show_custom_filter: true}

      {socket |> put_flash(:error, timed_out_message()) |> assign(:held_filter, held), params,
       load_data!(socket, params, options)}
    else
      params = %URLParams{params | custom_filter: nil}

      {put_flash(socket, :error, ListFilterGuard.refused_filter_message()), params,
       load_data!(socket, params, options)}
    end
  end

  defp timed_out_message,
    do:
      gettext(
        "Reading the list with that filter took too long, so the list shows unfiltered. Narrow the filter and apply it again."
      )

  # Whether the read failed on Postgres's `statement_timeout`. A dropped
  # connection does not count. The module is written as a bare name: AshQuick
  # does not depend on Postgrex.
  @doc false
  def timed_out?(error) do
    error
    |> inner_errors()
    |> Enum.any?(&(&1 |> Map.get(:error) |> timeout_cause?()))
  end

  defp timeout_cause?(%{__struct__: Postgrex.Error, postgres: %{code: :query_canceled}}),
    do: true

  defp timeout_cause?(message) when is_binary(message),
    do:
      message =~ "canceling statement due to statement timeout" or
        message =~ "(query_canceled)"

  defp timeout_cause?(_cause), do: false

  defp inner_errors(error) do
    case Ash.Error.to_error_class(error) do
      %{errors: [_ | _] = errors} -> errors
      class -> [class]
    end
  end

  @message_length 160

  defp raised_at(error, values) do
    "#{inspect(error.__struct__)}: #{summary(error, values)}\n#{frames(error)}"
  end

  # The message without Ash's bread crumbs, with values redacted, on one line
  # and cut short.
  defp summary(error, values) do
    summary =
      error
      |> Exception.message()
      |> redact(values)
      |> String.split("\n")
      |> Enum.reject(&(String.trim(&1) in ["", "Bread Crumbs:"] or bread_crumb?(&1)))
      |> Enum.join(" ")

    if String.length(summary) > @message_length,
      do: String.slice(summary, 0, @message_length) <> "…",
      else: summary
  end

  defp bread_crumb?(line), do: String.starts_with?(String.trim_leading(line), "> ")

  defp frames(%{stacktrace: %{stacktrace: [_ | _] = frames}}),
    do: Exception.format_stacktrace(frames)

  defp frames(_error), do: "    (no stack trace)\n"

  @redacted "[filter value]"

  # A quoted value is always redacted. A bare one only from four characters up,
  # or it would be cut out of other words.
  defp redact(message, values) do
    Enum.reduce(values, message, fn value, message ->
      message = String.replace(message, inspect(value), @redacted)

      if String.length(value) >= 4,
        do: String.replace(message, value, @redacted),
        else: message
    end)
  end

  # Sort order: the column the visitor picked, then the QuickView's `sort_by`,
  # then the action's own sort. The column goes through `sort_input/3`, which
  # refuses private fields and applies field policies. Putting it first shifts
  # the indexes Ash keeps of input sorts, so `sort_by` is not authorized as one.
  defp apply_sort(query, %URLParams{} = params, %Options{} = options) do
    query = maybe_apply_sort(query, options.sort_by)

    case URLParams.sort_input(params) do
      nil -> query
      sort -> Ash.Query.sort_input(query, sort, prepend?: true)
    end
  end

  defp maybe_apply_sort(query, nil), do: query
  defp maybe_apply_sort(query, sort_by), do: Ash.Query.sort(query, sort_by, prepend?: true)

  defp maybe_load_active(query, resource) do
    case AshQuick.Info.activation(resource) do
      nil -> query
      %{attribute: attribute} -> Ash.Query.load(query, attribute, strict?: true)
    end
  end

  def get_offset(nil, _), do: 0
  def get_offset(page, limit), do: (page - 1) * limit
end
