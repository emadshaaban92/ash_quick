defmodule ExampleWeb.Browser.SavedFiltersTest do
  @moduledoc """
  Saved filters in a real browser: saving the filter applied from its chips,
  where the focus goes as the dialog asks for a name, that a click on a
  saved filter's name ticks it once, and the rename and delete dialogs.
  `ExampleWeb.SavedFilterScenarioTest` covers what is saved and who may
  read it.
  """
  use ExampleWeb.BrowserCase

  setup do
    %{admin: admin} = roles()
    prefix = unique("Saved tent ")
    kept = product(name: prefix <> "kept", actor: admin)
    other = product(name: prefix <> "other", actor: admin)
    %{admin: admin, prefix: prefix, kept: kept, other: other}
  end

  defp filtered(operator, value) do
    text =
      %{
        "operator" => "and",
        "children" => [%{"field_name" => "name", "operator" => operator, "value" => value}]
      }
      |> JSON.encode!()
      |> :base64.encode()
      |> URI.encode_www_form()

    "/products?custom_filter=" <> text
  end

  defp save_as(conn, name) do
    conn
    |> click("#ash-quick-save-filter-button")
    |> assert_has("#ash-quick-saved-filter-modal[open]")
    |> click("#ash-quick-save-filter-name")
    |> type("#ash-quick-save-filter-name", name)
    |> press("#ash-quick-save-filter-name", "Enter")
  end

  defp saved_id(conn),
    do: read(conn, "document.querySelector('[data-saved-filter]').dataset.savedFilter")

  test "Save is pressed beside the chips, Enter saves, and the saved filter is ticked", ctx do
    %{conn: conn, admin: admin, kept: kept} = ctx

    conn
    |> log_in(admin)
    |> visit(filtered("equals", kept.name))
    |> connected()
    |> save_as("Kept")
    |> refute_has("#ash-quick-saved-filter-modal")
    |> assert_has("#flash-info", text: "Filter saved as “Kept”.")
    |> assert_has("[data-filter-chip=named]", text: "Kept")
    |> refute_has("#ash-quick-save-filter-button")
    |> click("#filters-menu-trigger")
    |> assert_has("[data-saved-filter] input:checked")
  end

  test "a click on a saved filter's name ticks it once, and the menu stays open", ctx do
    %{conn: conn, admin: admin, prefix: prefix, kept: kept, other: other} = ctx

    conn =
      conn
      |> log_in(admin)
      |> visit(filtered("equals", kept.name))
      |> connected()
      |> save_as("Kept")
      |> refute_has("#ash-quick-saved-filter-modal")

    id = saved_id(conn)

    conn
    |> visit(filtered("starts_with", prefix))
    |> connected()
    |> assert_has("td", text: other.name)
    |> click("#filters-menu-trigger")
    |> click(~s(label[for="filter_#{id}"]))
    |> assert_has("[data-filter-chip]", text: "Kept")
    |> refute_has("td", text: other.name)
    |> assert_has(~s(input[id="filter_#{id}"]:checked))
    |> assert_has("#filters-menu.dropdown-open")
    # A second click unticks it.
    |> click(~s(label[for="filter_#{id}"]))
    |> assert_has("td", text: other.name)
    |> refute_has("[data-filter-chip]", text: "Kept")
  end

  test "Rename and Delete each ask in a dialog that Enter answers", ctx do
    %{conn: conn, admin: admin, kept: kept} = ctx

    conn
    |> log_in(admin)
    |> visit(filtered("equals", kept.name))
    |> connected()
    |> save_as("Kept")
    |> refute_has("#ash-quick-saved-filter-modal")
    |> click("#filters-menu-trigger")
    |> click("[data-rename-saved-filter]")
    |> assert_has("#ash-quick-saved-filter-modal[open]")
    |> assert_has("#ash-quick-rename-filter-name[value=Kept]")
    |> type("#ash-quick-rename-filter-name", "Only ")
    |> press("#ash-quick-rename-filter-name", "Enter")
    |> refute_has("#ash-quick-saved-filter-modal")
    |> assert_has("#flash-info", text: "Saved filter renamed to “Only Kept”.")
    |> click("#filters-menu-trigger")
    |> click("[data-delete-saved-filter]")
    |> assert_has("#ash-quick-delete-filter-form", text: "Delete “Only Kept”?")
    |> click("#ash-quick-delete-filter-form button[type=submit]")
    |> refute_has("#ash-quick-saved-filter-modal")
    |> assert_has("#flash-info", text: "Saved filter “Only Kept” was deleted.")
  end
end
