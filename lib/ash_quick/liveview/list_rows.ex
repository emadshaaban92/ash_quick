defmodule AshQuick.LiveView.ListRows do
  @moduledoc false
  # Rows on a live list do not move unless the reader asks. A refetch re-reads
  # the rows on screen by id, with the list's search and filters and the
  # reader's scope, and puts each back in its place.
  #
  # A row that does not come back becomes a placeholder: "No longer available".
  # The same text covers a destroyed row, one that left the filter and one the
  # reader may no longer read. Why a record left is not the reader's to know.
  #
  # A record that now belongs on the page but is not on it is not inserted. A
  # bar offers a Reload. Whether to show it is decided by the reader's own read
  # (see `news?/6`).
  #
  # The reader's own actions read the list fresh.
  #
  # `:row_order` is the ids drawn, in order, placeholders included. `:data`
  # holds only the records still readable, so selection, bulk runs, row menus
  # and export never see placeholders.
  require Ash.Query
  import Phoenix.Component, only: [assign: 2, assign: 3]

  alias AshQuick.LiveView.ListRead

  @no_pending %{refresh?: false, candidates: %{}}

  def fresh_screen(page) do
    %{
      row_order: Enum.map(page.results, & &1.id),
      gone_rows: MapSet.new(),
      list_news: false,
      list_pending: @no_pending
    }
  end

  # Re-reads the rows on screen that are not placeholders, in screen order.
  # `after_refetch/4` works out which did not come back.
  defp read_rows!(socket, params, options, order, gone) do
    case Enum.reject(order, &MapSet.member?(gone, &1)) do
      [] ->
        []

      ids ->
        by_id =
          socket
          |> ListRead.list_query(params, options)
          |> Ash.Query.filter(id in ^ids)
          |> Ash.Query.page(limit: length(ids), offset: 0, count: false)
          |> Ash.read!()
          |> Map.fetch!(:results)
          |> Map.new(&{&1.id, &1})

        for id <- order, record = by_id[id], do: record
    end
  end

  # A notice for a row on screen, or for a record one shows, re-reads the rows.
  # One for a record off screen only checks whether to show the bar. With
  # nothing noted (a host's own `handle_live/4`), the rows are re-read.
  def refetch_rows(socket, params, options) do
    %{data: data, row_order: order, gone_rows: gone, list_pending: pending} = socket.assigns

    if pending.refresh? or pending.candidates == %{} do
      %{data | results: read_rows!(socket, params, options, order, gone)}
    else
      data
    end
  end

  def after_refetch(page, socket, params, options) do
    %{row_order: order, list_pending: pending} = socket.assigns
    back = MapSet.new(page.results, & &1.id)

    gone = for id <- order, not MapSet.member?(back, id), into: MapSet.new(), do: id

    news? =
      socket.assigns.list_news or
        (pending.candidates != %{} and
           news?(socket, params, options, order, gone, pending.candidates))

    socket
    |> assign(gone_rows: gone, list_news: news?, list_pending: @no_pending)
    |> keep_to_shown_rows(back)
  end

  # Whether a noted record that is not shown now belongs on the page. Decided by
  # the reader's own read of this page.
  #
  # A created record on the page is news. An updated one may have only moved up
  # from the next page, so it counts only when it sorts among the rows still
  # shown, or when the page was the last one.
  defp news?(socket, params, options, order, gone, candidates) do
    fresh = page_ids(socket, params, options)
    shown = order |> Enum.reject(&MapSet.member?(gone, &1)) |> MapSet.new()

    last_shown =
      fresh
      |> Enum.with_index()
      |> Enum.flat_map(fn {id, at} -> if MapSet.member?(shown, id), do: [at], else: [] end)
      |> Enum.max(fn -> -1 end)

    last_page? = length(order) < params.limit

    fresh
    |> Enum.with_index()
    |> Enum.any?(fn {id, at} ->
      case candidates do
        %{^id => :create} -> true
        %{^id => :update} -> last_page? or at < last_shown
        _not_told -> false
      end
    end)
  end

  # Only the ids on the reader's page: no loads, no count.
  defp page_ids(socket, params, options) do
    socket
    |> ListRead.read_query(params, options)
    |> Ash.Query.select([:id])
    |> Ash.Query.page(
      limit: params.limit,
      offset: ListRead.get_offset(params.page, params.limit),
      count: false
    )
    |> Ash.read!()
    |> Map.fetch!(:results)
    |> Enum.map(& &1.id)
  end

  # Ticks on rows no longer shown are removed. "All" stays ticked only while
  # every shown row is ticked.
  defp keep_to_shown_rows(socket, shown) do
    selected_rows = Map.get(socket.assigns, :selected_rows, %{})

    selected =
      for {id, "on"} <- selected_rows, MapSet.member?(shown, id), into: %{}, do: {id, "on"}

    selected =
      if selected_rows["all"] == "on" and MapSet.size(shown) > 0 and
           map_size(selected) == MapSet.size(shown),
         do: Map.put(selected, "all", "on"),
         else: selected

    row_actions =
      case Map.get(socket.assigns, :row_actions) do
        %{id: id} = open -> if(MapSet.member?(shown, id), do: open)
        nil -> nil
      end

    assign(socket, selected_rows: selected, row_actions: row_actions)
  end

  # Notes a notice before the refetch, so a delayed refetch knows everything
  # that woke it. A notice on the resource's collection topic names its record:
  # on screen, that row is refreshed. Off screen or a placeholder, a create or
  # update makes it a candidate for the bar. A notice on a record's own topic is
  # for a record a row shows, whatever its resource.
  def note_notice(socket, topic, %AshQuick.PubSub.Notice{} = notice, options) do
    current = socket.assigns.list_pending

    tenant =
      AshQuick.LiveView.Liveness.listen_tenant(
        options.resource,
        options.resource,
        AshQuick.Scope.tenant(socket.assigns.scope),
        socket.assigns.ash_action
      )

    pending =
      case notice do
        %{resource: resource, id: id} when resource == options.resource ->
          if topic == AshQuick.Topics.collection(resource, tenant),
            do: note_own(current, id, notice, socket.assigns),
            else: %{current | refresh?: true}

        _related ->
          %{current | refresh?: true}
      end

    # Unchanged means nothing to do, or a refetch is already pending.
    if pending == current,
      do: :ignore,
      else: {:ok, assign(socket, :list_pending, pending)}
  end

  defp note_own(pending, id, notice, %{row_order: order, gone_rows: gone} = assigns) do
    cond do
      id in order and not MapSet.member?(gone, id) -> %{pending | refresh?: true}
      assigns.list_news -> pending
      true -> note_candidate(pending, id, notice)
    end
  end

  defp note_candidate(pending, id, %{type: type}) when type in [:create, :update],
    do: %{pending | candidates: Map.update(pending.candidates, id, type, &max_kind(&1, type))}

  defp note_candidate(pending, _id, _destroy), do: pending

  # Created and then edited in one window is still a create.
  defp max_kind(:create, _type), do: :create
  defp max_kind(_kind, type), do: type
end
