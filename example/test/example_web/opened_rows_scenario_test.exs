defmodule ExampleWeb.OpenedRowsScenarioTest do
  @moduledoc """
  A form over a record reads the record through the page's details read, with
  the URL's read arguments that action declares.

  Over `Example.Test.OpenedRows`, which has no action named `:read`. The
  details read `:open` requires `arg__shelved`, and returns the row only when
  the argument matches it.
  """
  use ExampleWeb.FeatureCase, async: true

  alias Example.Test.OpenedRows

  @modal "#ash-quick-action-modal"
  @code_input ~s(#ash-quick-action-modal [name="form[code]"])

  setup %{conn: conn, admin: admin} do
    %{conn: log_in(conn, admin)}
  end

  defp crate(attrs) do
    OpenedRows
    |> Ash.Changeset.for_create(:create, Map.new(attrs))
    |> Ash.create!(authorize?: false)
  end

  defp stored(id), do: Ash.get!(OpenedRows, id, authorize?: false, not_found_error?: false)

  test "an update form opens and saves", %{conn: conn} do
    crate = crate(code: "Crate 1")

    conn
    |> visit(~p"/test/opened_rows/#{crate.id}/update?arg__shelved=false")
    |> fill_in(@code_input, "Code", with: "Crate 2")
    |> click_button("#{@modal} button", "Save")
    |> refute_has("#flash-error")

    assert stored(crate.id).code == "Crate 2"
  end

  test "a destroy confirmation opens and destroys", %{conn: conn} do
    crate = crate(code: "Crate 3")

    conn
    |> visit(~p"/test/opened_rows/#{crate.id}/destroy?arg__shelved=false")
    |> click_button("#{@modal} button", "Confirm")
    |> refute_has("#flash-error")

    assert stored(crate.id) == nil
  end

  test "a record the details read leaves out gets no form", %{conn: conn} do
    crate = crate(code: "Crate 4", shelved: true)

    conn
    |> visit(~p"/test/opened_rows/#{crate.id}/update?arg__shelved=false")
    |> refute_has("#{@modal} form")
    |> assert_has("h1", text: "404")
  end

  test "a read argument in the URL reaches the read", %{conn: conn} do
    crate = crate(code: "Crate 5", shelved: true)

    conn
    |> visit(~p"/test/opened_rows/#{crate.id}/update?arg__shelved=true")
    |> assert_has(~s(#{@code_input}[value="Crate 5"]))
  end

  # A link from a list carries the list's read arguments, such as its search.
  test "a read argument the details read does not declare is left out", %{conn: conn} do
    crate = crate(code: "Crate 6")

    query = "arg__shelved=false&arg__search=crate"

    conn
    |> visit("/test/opened_rows/#{crate.id}?#{query}")
    |> assert_has(~s([data-field="code"] dd), text: "Crate 6")
    |> visit("/test/opened_rows/#{crate.id}/update?#{query}")
    |> assert_has(~s(#{@code_input}[value="Crate 6"]))
    |> refute_has("h1", text: "404")
    |> fill_in(@code_input, "Code", with: "Crate 6b")
    |> click_button("#{@modal} button", "Save")
    |> refute_has("#flash-error")
    |> refute_has("h1", text: "404")
    |> assert_has(~s([data-field="code"] dd), text: "Crate 6b")
  end

  test "a URL the details read refuses shows not found, as the details page does", %{conn: conn} do
    crate = crate(code: "Crate 8")

    for query <- ["", "?arg__shelved=zzz"], path <- ["", "/update", "/destroy"] do
      conn
      |> visit("/test/opened_rows/#{crate.id}#{path}#{query}")
      |> refute_has("#{@modal} form")
      |> assert_has("h1", text: "404")
    end
  end

  test "a page that names no details read uses the primary read", %{conn: conn} do
    crate = crate(code: "Crate 7", shelved: true)

    conn
    |> visit(~p"/test/opened_rows_primary/#{crate.id}")
    |> assert_has(~s([data-field="code"] dd), text: "Crate 7")
    |> visit(~p"/test/opened_rows_primary/#{crate.id}/update")
    |> assert_has(~s(#{@code_input}[value="Crate 7"]))
  end
end
