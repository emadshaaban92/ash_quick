defmodule Example.Test.NeighbourQueueLive.Quick do
  @moduledoc """
  A work queue over `Example.Catalog.Product`: the list holds the active
  products, and a details page of its own, `action_read.html.heex`, places
  the previous/next arrows and a Done button.

  Done deactivates the product, which takes it out of the list's filter, and
  opens the next product that is not tagged `:staff_pick`. When the kept page
  of rows has run out, it reads the page again. Routed only in the test
  build.
  """
  require Ash.Expr

  use AshQuick.LiveView.QuickView,
    resource: Example.Catalog.Product,
    base_filter: Ash.Expr.expr(active == true),
    list: [fields: [:name, :tags]],
    details: [fields: [:name]]

  alias AshQuick.LiveView.Neighbours

  @impl true
  def handle_event("done", _params, socket) do
    Ash.update!(socket.assigns.record, %{}, action: :deactivate, scope: socket.assigns.scope)

    where = [where: &(:staff_pick not in &1.tags)]

    path =
      Neighbours.neighbour_path(socket, :next, where) || Neighbours.first_path(socket, where)

    {:noreply, push_patch(socket, to: path || socket.assigns.base_path)}
  end
end
