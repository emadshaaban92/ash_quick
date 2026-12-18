defmodule AshQuick.LiveView.Neighbours do
  @moduledoc """
  The records before and after the one a details page shows, in the list the
  visitor came from.

  A row's "View details" link keeps the list's query in the details URL: its
  search, filters, sort, page and page size. The details page also keeps
  the list's page of rows. That page is a snapshot. It is not read again
  while a details page is open, so a record that changes, or leaves the
  filter, keeps its place in it.

  The default details header draws two arrows and a counter from the
  snapshot. See `AshQuick.Components.neighbour_nav/1`.

    * An arrow inside the page is a link, and runs no query.
    * An arrow at the first or last row reads the page before or after with
      the list's own read. That page becomes the snapshot and the URL's
      `page`, so "Back to list" opens it.
    * A details page opened with no list before it, by a reload or a link
      from another page, shows no arrows. It starts no read. "Back to list"
      still works.

  Every read is the list's read with the visitor's scope. So a visitor never
  gets a link to a record the list would not show them.

  ## From your own events

  A QuickView can move on from its own event, such as a button that saves
  the record and opens the next one:

      def handle_event("done", _params, socket) do
        # ... your own write ...
        path =
          AshQuick.LiveView.Neighbours.neighbour_path(socket, :next) ||
            AshQuick.LiveView.Neighbours.first_path(socket)

        {:noreply, push_patch(socket, to: path || socket.assigns.base_path)}
      end

  `neighbour_path/3` reads nothing. It answers from the snapshot, so it works
  after your write has changed the record or moved it out of the filter.
  `first_path/2` is for when the snapshot has no further row. It reads the
  current page again. After your writes have removed rows from the filter,
  the rows that followed have moved up into this page, and the next page by
  number would skip them.

  Both take `:where`, a function of one row that says whether the row may be
  picked. A row is a record as the list loaded it.
  """
  import Phoenix.Component, only: [assign: 3]

  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.ListFilterGuard
  alias AshQuick.LiveView.ListRead
  alias AshQuick.LiveView.SavedFilters
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.QuickView.Options

  @snapshot :ash_quick_neighbours

  @typedoc "Which neighbour: the row before or the row after."
  @type direction :: :previous | :next

  @typedoc """
  What `AshQuick.Components.neighbour_nav/1` draws, as the `@neighbours`
  assign of a details page. An arrow is a path, `:read` when the neighbour
  is on another page, or `nil` at an end. `:count` is `nil` when the list's
  action does not count.
  """
  @type t :: %{
          previous: String.t() | :read | nil,
          next: String.t() | :read | nil,
          position: pos_integer(),
          count: non_neg_integer() | nil
        }

  @doc """
  The path of the details page of the row before or after the current
  record, with the list's query carried, or `nil`.

  It answers from the kept page of rows and reads nothing. It is `nil` when
  that page has no such row, when the record is not in it, and when there is
  no kept page.

  ## Options

    * `:where` — a function of one row. Rows it returns a falsy value for
      are skipped. A row holds its values as the list read them.
  """
  @spec neighbour_path(Phoenix.LiveView.Socket.t(), direction(), keyword()) :: String.t() | nil
  def neighbour_path(socket, direction, opts \\ []) when direction in [:previous, :next] do
    where = Keyword.get(opts, :where, fn _row -> true end)
    %{params: %URLParams{} = params} = socket.assigns

    with %{rows: rows} <- kept(socket, params),
         {before, [_current | later]} <- split(rows, params.id),
         candidates = if(direction == :next, do: later, else: Enum.reverse(before)),
         %{id: id} <- Enum.find(candidates, where) do
      details_path(socket, params, id)
    else
      _no_row -> nil
    end
  end

  @doc """
  Reads the current page of the list again and returns the path of the
  details page of its first row, with the list's query carried, or `nil`.

  The read is the list's own, with the visitor's scope. On a details page
  with no kept page of rows, it reads through the list's default action.
  The current record is never picked. The kept page of rows stays as it
  was.

  ## Options

    * `:where` — a function of one row. Rows it returns a falsy value for
      are skipped. Here a row holds the values just read.
  """
  @spec first_path(Phoenix.LiveView.Socket.t(), keyword()) :: String.t() | nil
  def first_path(socket, opts \\ []) do
    where = Keyword.get(opts, :where, fn _row -> true end)
    %{params: %URLParams{} = params, options: %Options{} = options} = socket.assigns

    with %{results: rows} <- read_page(socket, kept(socket, params), params, options),
         %{id: id} <- Enum.find(rows, &(not same_id?(&1.id, params.id) and where.(&1))) do
      details_path(socket, params, id)
    else
      _no_row -> nil
    end
  end

  @doc false
  # The list marks the page it holds. A details page takes the rows from `:data`
  # when it opens, since a live list changes them until then.
  def listed(socket, %URLParams{} = params, action) do
    assign(socket, @snapshot, %{
      key: key(params),
      action: action.name,
      page: params.page,
      limit: params.limit,
      rows: nil
    })
  end

  @doc false
  def on_details(socket, %URLParams{} = params) do
    case kept(socket, params) do
      %{} = snapshot ->
        socket |> assign(@snapshot, snapshot) |> draw(params)

      nil ->
        assign(socket, :neighbours, nil)
    end
  end

  # The kept page, when it is the page the URL names and holds the record.
  defp kept(socket, %URLParams{} = params) do
    with %{} = snapshot <- socket.assigns[@snapshot],
         true <- snapshot.key == key(params),
         %{rows: rows} = snapshot <- with_rows(snapshot, socket.assigns[:data]),
         true <- Enum.any?(rows, &same_id?(&1.id, params.id)) do
      snapshot
    else
      _other -> nil
    end
  end

  defp with_rows(%{rows: nil} = snapshot, %{results: rows} = page),
    do:
      Map.merge(snapshot, %{
        rows: rows,
        count: Map.get(page, :count),
        more?: Map.get(page, :more?) == true,
        ended: []
      })

  defp with_rows(%{rows: nil}, _no_page), do: nil
  defp with_rows(snapshot, _page), do: snapshot

  # The id of a URL is a string, whatever the key's type.
  defp same_id?(id, other), do: to_string(id) == to_string(other)

  defp split(rows, id), do: Enum.split_while(rows, &(not same_id?(&1.id, id)))

  # Says which list query a page of rows belongs to. The limit counts only when
  # the URL sets one: a details URL is sized by the default list, and a second
  # list can have another default.
  defp key(%URLParams{} = params) do
    {params.limit_given? && params.limit, params.page, params.search, params.sort,
     params.selected_filters,
     params.custom_filter && CustomFilter.to_string!(params.custom_filter)}
  end

  defp details_path(socket, %URLParams{} = params, id),
    do: URLParams.full_path(socket.assigns.base_path, URLParams.to_details_params(params, id))

  defp draw(socket, %URLParams{} = params) do
    snapshot = socket.assigns[@snapshot]
    {before, [_current | later]} = split(snapshot.rows, params.id)

    previous =
      case List.last(before) do
        %{id: id} -> details_path(socket, params, id)
        nil -> if snapshot.page > 1 and :previous not in snapshot.ended, do: :read
      end

    next =
      case later do
        [%{id: id} | _] -> details_path(socket, params, id)
        [] -> if snapshot.more? and :next not in snapshot.ended, do: :read
      end

    assign(socket, :neighbours, %{
      previous: previous,
      next: next,
      position: (snapshot.page - 1) * snapshot.limit + length(before) + 1,
      count: snapshot.count
    })
  end

  @doc false
  # An arrow at the edge of the kept page. The event can be sent by hand, so a
  # direction with a row in the page goes to that row, and one with no kept
  # page does nothing.
  def cross_page(socket, direction, %Options{} = options) when direction in [:previous, :next] do
    case {socket.assigns[:neighbours], neighbour_path(socket, direction)} do
      {nil, _path} ->
        socket

      {_drawn, path} when is_binary(path) ->
        Phoenix.LiveView.push_patch(socket, to: path)

      {%{^direction => :read}, nil} ->
        turn_page(socket, direction, options)

      _at_an_end ->
        socket
    end
  end

  defp turn_page(socket, direction, %Options{} = options) do
    %{params: %URLParams{} = params} = socket.assigns
    snapshot = socket.assigns[@snapshot]
    page = if direction == :next, do: snapshot.page + 1, else: snapshot.page - 1
    turned = %URLParams{params | page: page}

    case read_page(socket, snapshot, turned, options) do
      %{results: [_ | _] = rows} = read ->
        row = if direction == :next, do: hd(rows), else: List.last(rows)

        socket
        |> assign(@snapshot, %{
          snapshot
          | key: key(turned),
            page: page,
            rows: rows,
            count: Map.get(read, :count),
            more?: Map.get(read, :more?) == true,
            ended: []
        })
        |> Phoenix.LiveView.push_patch(to: details_path(socket, turned, row.id))

      # The rows there are gone since the kept page was read.
      _no_rows ->
        socket
        |> assign(@snapshot, %{snapshot | ended: [direction | snapshot.ended]})
        |> draw(params)
    end
  end

  defp read_page(socket, snapshot, %URLParams{} = params, %Options{} = options) do
    reader = reader(socket, snapshot, options)
    {_socket, params} = guard(socket, params, reader.assigns.ash_action, options)

    # From the URL, not from the list's assigns: a details page opened from a
    # link never ran the list.
    ticked = SavedFilters.ticked(socket, params, reader.assigns.ash_action, options)
    reader = put_in(reader.assigns[:ticked_saved_filters], ticked)
    params = if snapshot, do: %URLParams{params | limit: snapshot.limit}, else: params
    load(reader, params, options)
  end

  # What `ListRead` reads of a socket. The page's own action is the details
  # read, so the list's action stands in for it. The scope is the visitor's.
  defp reader(socket, snapshot, %Options{} = options) do
    action = if snapshot, do: snapshot.action, else: options.list_default_action

    %{
      view: socket.view,
      assigns: %{
        ash_action: Ash.Resource.Info.action(options.resource, action),
        scope: socket.assigns[:scope],
        ticked_saved_filters: []
      }
    }
  end

  # The list drops the rows of a link's filter that it refuses before it reads.
  # A read here drops the same rows, so it sees what the list would show.
  defp guard(socket, params, action, options),
    do: ListFilterGuard.drop_refused_rows(socket, params, action, options)

  # A filter from a link can still fail in the data layer. The list then reads
  # without it and says so. Here the read counts as one with no rows.
  defp load(reader, %URLParams{} = params, %Options{} = options) do
    ListRead.load_data!(reader, params, options)
  rescue
    error -> if Ash.Error.ash_error?(error), do: nil, else: reraise(error, __STACKTRACE__)
  end
end
