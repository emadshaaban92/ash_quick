defmodule ExampleWeb.CustomDetailsScenarioTest do
  @moduledoc """
  `Example.Test.CustomDetailsLive.Quick` at `/test/custom_details` is a host's
  own details page, drawn from AshQuick's public details components. Each
  piece must draw what the default page draws, and act as it does.
  """
  use ExampleWeb.FeatureCase, async: true

  setup %{admin: admin} do
    brand = brand(name: "Northwind Outfitters", actor: admin)
    product = product(name: "Four-season tent", brand: brand, actor: admin)

    %{brand: brand, product: product}
  end

  test "the header has the title, the back link, its own control and the actions", ctx do
    %{conn: conn, admin: admin, product: product} = ctx

    conn
    |> log_in(admin)
    |> visit(~p"/test/custom_details/#{product.id}")
    |> assert_has("#details h1 span", text: product.name, exact: true)
    |> assert_has(~s(#details a[aria-label="Back to list"][href="/test/custom_details"]))
    |> assert_has("#details header p > span", text: "Created by #{admin.name}")
    |> assert_has("#details button", text: "Update", exact: true)
    |> refute_has("#details button", text: "Delete")
    |> within("#details-more-actions-dropdown", &assert_has(&1, "a", text: "Delete"))
    |> click_button("#ping", "Ping")
    |> assert_has("[role=alert]", text: "Pinged")
  end

  test "a field's value is drawn as on the default page", ctx do
    %{conn: conn, admin: admin, brand: brand, product: product} = ctx

    {:ok, default, _html} = conn |> log_in(admin) |> live(~p"/products/#{product.id}")
    {:ok, custom, _html} = conn |> log_in(admin) |> live(~p"/test/custom_details/#{product.id}")

    for {id, field} <- [price: "price", brand: "brand.name"] do
      drawn = inner(default, ~s([data-field="#{field}"] dd))
      assert inner(custom, "##{id}") == drawn
      assert inner(custom, ~s(#custom-details [data-field="#{field}"] dd)) == drawn
    end

    assert has_element?(custom, ~s(#brand a[href="/brands/#{brand.id}"]), brand.name)
  end

  test "the action button opens its action, and only for a reader who may run it", ctx do
    %{conn: conn, admin: admin, viewer: viewer, product: product} = ctx

    conn
    |> log_in(admin)
    |> visit(~p"/test/custom_details/#{product.id}")
    |> click_button("#reprice button", "Change price")
    |> assert_path(~p"/test/custom_details/#{product.id}/reprice")

    conn
    |> log_in(viewer)
    |> visit(~p"/test/custom_details/#{product.id}")
    |> assert_has("#custom-details h1", text: product.name)
    |> refute_has("#reprice button")
    |> refute_has("#details button", text: "Update")
  end

  test "an action button is named by its action, and an activation already done is not drawn",
       ctx do
    %{conn: conn, admin: admin, product: product} = ctx

    conn
    |> log_in(admin)
    |> visit(~p"/test/custom_details/#{product.id}")
    |> assert_has("#activation button", text: "Deactivate", exact: true)
    |> refute_has("#activation button", text: "Activate", exact: true)
  end

  test "a record that is not there shows the not-found page", ctx do
    %{conn: conn, admin: admin} = ctx

    conn
    |> log_in(admin)
    |> visit(~p"/test/custom_details/#{Ash.UUID.generate()}")
    |> assert_has("h1", text: "404")
    |> refute_has("#custom-details")
  end

  defp inner(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(":root > *")
    |> LazyHTML.to_html()
  end
end
