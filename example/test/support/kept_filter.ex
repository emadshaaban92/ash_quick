defmodule Example.Test.KeptFilterLive do
  @moduledoc """
  A page of the host's own that draws `AshQuick.LiveView.Components.FilterForm`
  outside a list, over `Example.Test.FilterFields`: it keeps the filter the
  form applies, as text, and links to the list filtered by it. `?filter=`
  opens the form with a filter, as one copied from a list's link.

  "Count" hands the form new assigns, a label, with the same filter.
  """
  use Phoenix.LiveView

  alias AshQuick.LiveView.Components.FilterForm

  @impl true
  def mount(params, _session, socket),
    do: {:ok, assign(socket, filter: params["filter"], applied: 0, count: 0)}

  @impl true
  def handle_event("count", _params, socket),
    do: {:noreply, update(socket, :count, &(&1 + 1))}

  @impl true
  def handle_info({:filter_applied, filter}, socket),
    do: {:noreply, socket |> assign(filter: filter) |> update(:applied, &(&1 + 1))}

  @impl true
  def render(assigns) do
    ~H"""
    <div id="kept-filter-page">
      <button id="count" type="button" phx-click="count">Count {@count}</button>
      <p id="applied">Applied {@applied} times</p>

      <a
        :if={@filter}
        id="kept-filter"
        href={"/test/filter_fields?" <> URI.encode_query(custom_filter: @filter)}
      >
        Open the list
      </a>
      <p :if={!@filter} id="no-kept-filter">No filter kept</p>

      <.live_component
        module={FilterForm}
        id="kept-filter-form"
        resource={Example.Test.FilterFields}
        scope={@scope}
        filter={@filter}
        filterable={[:code, :salary, :active]}
        labels={%{"code" => "Reference code", "active" => "Active (#{@count})"}}
        submit_label="Keep filter"
        on_apply={&send(self(), {:filter_applied, &1})}
      />
    </div>
    """
  end
end
