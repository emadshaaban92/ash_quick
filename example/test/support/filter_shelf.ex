defmodule Example.Test.FilterShelfLive do
  @moduledoc """
  A page of the host's own that keeps a filter as text and uses it through
  `AshQuick.FilterText`, over `Example.Test.FilterFields`: a shelf of
  records. It shows the records the filter selects for the reader, says
  what the filter does, and links to the list filtered by it.

  `?filter=` is the shelf's own filter, and `?inside=` the filter of the
  shelf it sits in: a record is on the shelf when both keep it. "Only
  active" adds one row to the shelf's own filter.
  """
  use Phoenix.LiveView

  alias AshQuick.FilterText
  alias AshQuick.LiveView.Components.FilterForm
  alias Example.Test.FilterFields

  @filterable [:code, :salary, :active]
  @labels %{"code" => "Reference code"}

  @impl true
  def mount(params, _session, socket),
    do: {:ok, socket |> assign(filter: params["filter"], inside: params["inside"]) |> shelve()}

  @impl true
  def handle_event("only_active", _params, socket) do
    {:ok, filter} = FilterText.narrow(socket.assigns.filter, :active, :equals, true)
    {:noreply, socket |> assign(filter: filter) |> shelve()}
  end

  @impl true
  def handle_info({:filter_applied, filter}, socket),
    do: {:noreply, socket |> assign(filter: filter) |> shelve()}

  defp shelve(socket) do
    %{filter: filter, inside: inside, scope: scope} = socket.assigns

    # Field policies are asked of the query's own read action.
    index = Ash.Query.for_read(FilterFields, :index, %{}, scope: scope)

    with {:ok, joined} <- FilterText.all([inside, filter]),
         {state, query} when state in [:ok, :dropped] <-
           FilterText.query(index, joined, scope, filterable: @filterable) do
      codes = query |> Ash.read!() |> Map.fetch!(:results) |> Enum.map(& &1.code)
      assign(socket, joined: joined, state: state, codes: Enum.sort(codes))
    else
      {:error, reason} -> assign(socket, joined: nil, state: reason, codes: [])
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, filterable: @filterable, labels: @labels)

    ~H"""
    <div id="filter-shelf-page">
      <p :if={@state == :dropped} id="shelf-dropped">Parts of this shelf's filter were left out</p>
      <p :if={@state in [:invalid, :too_large]} id="shelf-refused">No shelf: {@state}</p>

      <FilterText.summary
        id="shelf-summary"
        filter={@joined}
        resource={FilterFields}
        scope={@scope}
        filterable={@filterable}
        action={:index}
        labels={@labels}
      />

      <a id="shelf-list" href={FilterText.list_path("/test/filter_fields", @joined)}>
        Open the list
      </a>

      <ul id="shelf-records">
        <li :for={code <- @codes}>{code}</li>
      </ul>

      <button id="only-active" type="button" phx-click="only_active">Only active</button>

      <.live_component
        module={FilterForm}
        id="shelf-filter-form"
        resource={FilterFields}
        scope={@scope}
        filter={@filter}
        filterable={@filterable}
        labels={@labels}
        on_apply={&send(self(), {:filter_applied, &1})}
      />
    </div>
    """
  end
end
