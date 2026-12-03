defmodule ExampleWeb.BulkInputsScenarioTest do
  @moduledoc """
  A bulk action's form reads a post, and shows an error, as a single form
  does. Driven on `Example.Test.BulkInputs`.
  """
  use ExampleWeb.FeatureCase, async: true

  alias Example.Test.BulkInputs

  @bulk "a[phx-click*='bulk_action']"
  @modal "#ash-quick-action-modal"

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  test "a secret left blank keeps each row's own value", %{conn: conn} do
    first = crate(tag: "old", pin: "first-pin")
    second = crate(tag: "old", pin: "second-pin")

    conn
    |> visit("/test/bulk_inputs")
    |> tick_rows([first.id, second.id])
    |> click_link(@bulk, "Retag")
    |> assert_has("#{@modal} input[name='form[pin]']")
    |> fill_in("#{@modal} input", "Tag", with: "fresh")
    |> click_button("#{@modal} button", "Save")
    |> refute_has(@modal)
    |> refute_has("#flash-error")

    assert %{tag: "fresh", pin: "first-pin"} = Ash.reload!(first, authorize?: false)
    assert %{tag: "fresh", pin: "second-pin"} = Ash.reload!(second, authorize?: false)
  end

  test "a typed secret goes to every row", %{conn: conn} do
    first = crate(pin: "first-pin")
    second = crate(pin: "second-pin")

    conn
    |> visit("/test/bulk_inputs")
    |> tick_rows([first.id, second.id])
    |> click_link(@bulk, "Retag")
    |> fill_in("#{@modal} input", "Pin", with: "shared-pin")
    |> click_button("#{@modal} button", "Save")
    |> refute_has(@modal)

    assert Ash.reload!(first, authorize?: false).pin == "shared-pin"
    assert Ash.reload!(second, authorize?: false).pin == "shared-pin"
  end

  describe "the page's adjust_form/2" do
    test "runs on the bulk form, over an empty record", %{conn: conn} do
      crate = crate([])

      conn
      |> visit("/test/bulk_inputs")
      |> tick_rows([crate.id])
      |> click_link(@bulk, "Retag")
      |> assert_has(@modal, text: "For every selected crate")
      |> visit("/test/bulk_inputs/#{crate.id}/retag")
      |> assert_has(@modal, text: "For this crate")
    end

    test "runs again on each change, and a field it hides keeps each row's value", ctx do
      first = crate(pin: "first-pin")
      second = crate(pin: "second-pin")

      ctx.conn
      |> visit("/test/bulk_inputs")
      |> tick_rows([first.id, second.id])
      |> click_link(@bulk, "Retag")
      |> fill_in("#{@modal} input", "Pin", with: "typed-pin")
      |> fill_in("#{@modal} input", "Tag", with: "public")
      |> refute_has("#{@modal} input[name='form[pin]']")
      |> click_button("#{@modal} button", "Save")
      |> refute_has(@modal)
      |> refute_has("#flash-error")

      assert %{tag: "public", pin: "first-pin"} = Ash.reload!(first, authorize?: false)
      assert %{tag: "public", pin: "second-pin"} = Ash.reload!(second, authorize?: false)
    end
  end

  # A picker shows its error only once it was used or the form was submitted.
  test "a required picker left empty says so when saved", %{conn: conn} do
    crate = crate([])

    conn
    |> visit("/test/bulk_inputs")
    |> tick_rows([crate.id])
    |> click_link(@bulk, "Shelve")
    |> refute_has("#form_shelf_id-errors p")
    |> click_button("#{@modal} button", "Save")
    |> assert_has("#form_shelf_id-errors p", text: "is required")
    |> refute_has("#flash-error")

    assert Ash.reload!(crate, authorize?: false).shelf_id == crate.shelf_id
  end

  defp crate(attrs) do
    shelf = Ash.create!(BulkInputs.Shelf, %{name: unique("Shelf ")}, authorize?: false)

    Ash.create!(
      BulkInputs,
      Map.merge(%{code: unique("C"), shelf_id: shelf.id}, Map.new(attrs)),
      authorize?: false
    )
  end
end
