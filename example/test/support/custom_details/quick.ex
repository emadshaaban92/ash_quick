defmodule Example.Test.CustomDetailsLive.Quick do
  @moduledoc """
  A details page of a host's own over `Example.Catalog.Product`, drawn in
  `action_read.html.heex` from AshQuick's public details components: the
  not-found page, the header with a control of its own, one field's value,
  an action button and the field rows. Routed only in the test build.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Catalog.Product,
    list: [fields: [:name]],
    details: [fields: [:name, :price, [brand: :name]], featured_actions: [:update]]

  @impl true
  def handle_event("ping", _params, socket) do
    {:noreply, put_flash(socket, :info, "Pinged")}
  end
end
