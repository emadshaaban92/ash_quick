defmodule ExampleWeb.FormScenarioTest do
  @moduledoc """
  The generated form, past the happy path the create flow already covers.

  A QuickView writes no form. Which inputs appear comes from the action's
  `accept` list and each field's Ash type; which of them this actor may fill in
  comes from `read_only_fields`; and whether the save lands at all comes from
  the resource's validations and its optimistic lock.

  The lock is the part that only a page can test. Losing a concurrent write is
  silent — the second save simply overwrites the first and neither person is
  told — so a lock is worth having exactly insofar as it *surfaces*, which is
  not a question an action-level test can ask.
  """
  use ExampleWeb.FeatureCase, async: true

  require Ash.Query

  import ExUnit.CaptureLog

  alias Example.Catalog.{Brand, Product}
  alias Example.Test.PlainBrand

  setup %{admin: admin} do
    brand = brand(name: "Northwind Outfitters", actor: admin)
    category = category(name: "Tents", actor: admin)

    %{
      brand: brand,
      category: category,
      product: product(name: "Four-season tent", brand: brand, category: category, actor: admin)
    }
  end

  describe "a refused save" do
    test "says what was wrong and leaves the record alone", ctx do
      %{conn: conn, admin: admin, product: product} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products/#{product.id}/update")
      |> fill_in("Name", with: "")
      |> click_button("Save")
      # Still on the form. An error that names an input is shown at that input,
      # not as a flash: `flash_form_errors/2` only flashes errors under
      # `:_form`.
      |> assert_has("[phx-feedback-for='form[name]'], .text-error", text: "is required")
      |> refute_has("#flash-error")
      |> assert_has("form[id='#{product.id}-form']")

      assert Ash.reload!(product, authorize?: false).name == "Four-season tent"
    end

    test "a duplicate on a unique identity is refused the same way", ctx do
      %{conn: conn, admin: admin, product: product} = ctx

      taken = product(name: "Two-person tent", actor: admin)

      conn
      |> log_in(admin)
      |> visit(~p"/products/#{product.id}/update")
      |> fill_in("Sku", with: taken.sku)
      |> click_button("Save")
      |> assert_has(".text-error", text: "has already been taken")
      |> refute_has("#flash-error")
      |> refute_has("*", text: "Input Invalid")
      |> assert_has("form[id='#{product.id}-form']")

      assert Ash.reload!(product, authorize?: false).sku != taken.sku
    end
  end

  describe "a value refused by a match/2 validation" do
    # Every error `match/2` raises carries its `%Regex{}` as a var, and a Regex
    # has no `String.Chars`. Turning every var into a string would crash the
    # LiveView, and the person would never see the validation's message.
    test "is shown, and the page is still there to correct it", %{conn: conn, admin: admin} do
      code = Integer.to_string(System.unique_integer([:positive]))

      conn
      |> log_in(admin)
      |> visit(~p"/test/digits_only/create")
      |> fill_in("Code", with: "12ab")
      |> fill_in("Name", with: "Digits")
      |> click_button("Save")
      # Under the input it is about, and only there.
      |> assert_has(".text-error", text: "must be digits")
      |> refute_has("#flash-error")
      |> unwrap(fn view ->
        assert Process.alive?(view.pid)
        render(view)
      end)
      # The same page takes the corrected value, which a dead one could not.
      |> fill_in("Code", with: code)
      |> click_button("Save")
      |> refute_has("#flash-error")

      assert Example.Test.DigitsOnly
             |> Ash.read!(authorize?: false)
             |> Enum.any?(&(&1.code == code))
    end

    test "renders a regex the message names as the regex, not a crash", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/test/digits_only/create")
      |> fill_in("Code", with: "123")
      |> fill_in("Name", with: "Digits")
      |> fill_in("Ref", with: "abc")
      |> click_button("Save")
      |> assert_has(".text-error", text: "must match ~r/^[A-Z]+$/")
      |> refute_has("#flash-error")
      |> unwrap(fn view ->
        assert Process.alive?(view.pid)
        render(view)
      end)
    end

    # `:quick` sets `ref` itself, to a value the validation refuses, and has no
    # input for it. There is no place on the form for the error, so it is
    # flashed.
    test "on a field the form has no input for is flashed", %{conn: conn, admin: admin} do
      conn
      |> log_in(admin)
      |> visit(~p"/test/digits_only/create?action=quick")
      |> refute_has("label", text: "Ref")
      |> fill_in("Code", with: "123")
      |> fill_in("Name", with: "Digits")
      |> click_button("Save")
      |> assert_has("#flash-error", text: "Ref: must match ~r/^[A-Z]+$/")
      |> assert_has("button", text: "Save")
    end

    # Two refusals in one submit both show beside their inputs. Where an error
    # shows depends on its field, not on how many there are.
    test "is shown beside another refusal in the same submit", %{conn: conn, admin: admin} do
      conn
      |> log_in(admin)
      |> visit(~p"/test/digits_only/create")
      |> fill_in("Code", with: "12ab")
      |> click_button("Save")
      |> assert_has(".text-error", text: "must be digits")
      |> assert_has(".text-error", text: "is required")
      |> unwrap(fn view ->
        assert Process.alive?(view.pid)
        render(view)
      end)
      |> assert_has("button", text: "Save")
    end
  end

  describe "a second create action on the same resource" do
    test "is reached by ?action=, and its form offers only what it accepts", ctx do
      %{conn: conn, admin: admin, brand: brand, category: category} = ctx

      # `quick_view/3` serves no `/<action>` route, so the query parameter is the
      # only way to a create action that is not the default one.
      session =
        conn
        |> log_in(admin)
        |> visit(~p"/products/create?action=quick_add")

      # `:quick_add` accepts sku, name, price and the two relationships. It does
      # not accept description or tags, which the generic create form offers.
      session
      |> assert_has("label", text: "Sku")
      |> assert_has("label", text: "Price")
      |> refute_has("label", text: "Description")
      |> refute_has("label", text: "Tags")

      # The generic form does offer them, so the refutals above are about the
      # action's accept list, not about inputs that never render.
      conn
      |> log_in(admin)
      |> visit(~p"/products/create")
      |> assert_has("label", text: "Description")
      |> assert_has("label", text: "Tags")

      sku = unique("SKU")

      session
      |> fill_in("Sku", with: sku)
      |> fill_in("Name", with: "Quick-added tent")
      |> fill_in("Price", with: "99.00")
      |> select_entry("Brand", brand.name)
      |> select_entry("Category", category.name)
      |> click_button("Save")

      created = by_sku(sku)
      assert created.name == "Quick-added tent"
      assert created.brand_id == brand.id

      # Recorded under the action that ran, not under "create". That is the
      # reason to have a second create action.
      assert audited_actions(created.id) == [:quick_add]
    end
  end

  describe "the input a field's type produces" do
    test "is chosen from the Ash type, with nothing said about it on the view", ctx do
      %{conn: conn, admin: admin, product: product} = ctx

      session =
        conn
        |> log_in(admin)
        |> visit(~p"/products/#{product.id}/update")
        # `:text`, not `:string`. The only difference is the input drawn: a
        # `:string` field beside it is a one-line input.
        |> assert_has("textarea[name='form[description]']")
        |> assert_has("input[type='text'][name='form[name]']")
        # `:money` is its amount, as the decimal underneath, beside the
        # currency it was stored with.
        |> assert_has("input[name='form[price][amount]'][value='10.00']")
        |> assert_has("select[name='form[price][currency]'] option[selected]", text: "USD")

      # An array of atoms offers exactly the values its `one_of` constraint
      # names, humanized. Neither the view nor the form spells them out.
      assert dropdown_entries(session, "Tags") == ["New", "Sale", "Clearance", "Staff Pick"]
    end

    test "an array of atoms saves the values that were picked", ctx do
      %{conn: conn, admin: admin, product: product} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products/#{product.id}/update")
      |> select_entry("Tags", "Sale")
      |> click_button("Save")

      assert Ash.reload!(product, authorize?: false).tags == [:sale]
    end
  end

  describe "a read-only field" do
    test "is absent from the form of an actor the check refuses", ctx do
      %{conn: conn, admin: admin, editor: editor, product: product} = ctx

      # `read_only :price, writable_if: RoleIsAdminOnly, on: [:update]`. The
      # editor may update the product and gets every other input, but no Price.
      conn
      |> log_in(editor)
      |> visit(~p"/products/#{product.id}/update")
      |> assert_has("label", text: "Name")
      |> refute_has("label", text: "Price")

      # The admin's form of the same action does offer it, so the refutal is
      # about the check, not about a field that never renders.
      conn
      |> log_in(admin)
      |> visit(~p"/products/#{product.id}/update")
      |> assert_has("label", text: "Price")
    end

    test "is dropped from the changeset when the payload carries it anyway", ctx do
      %{conn: conn, editor: editor, product: product} = ctx

      was = Ash.reload!(product, authorize?: false).price

      # A missing input does not stop anyone from adding the key to the payload,
      # for example in DevTools. The name sent with it is saved, so the save
      # ran, and only the read-only value did not change.
      conn
      |> log_in(editor)
      |> visit(~p"/products/#{product.id}/update")
      |> unwrap(fn view ->
        view
        |> form("form[id='#{product.id}-form']", %{"form" => %{"name" => "Forged"}})
        |> render_submit(%{"form" => %{"price" => %{"amount" => "1.00", "currency" => "USD"}}})
      end)

      saved = Ash.reload!(product, authorize?: false)
      assert saved.name == "Forged"
      assert saved.price == was
    end
  end

  describe "the optimistic lock" do
    test "the second of two concurrent editors is told the record moved", ctx do
      %{conn: conn, admin: admin, brand: brand} = ctx

      # Two tabs left open on the same record. Each form holds it as it was at
      # version 1.
      first = conn |> log_in(admin) |> visit(~p"/brands/#{brand.id}/update")
      second = conn |> log_in(admin) |> visit(~p"/brands/#{brand.id}/update")

      first
      |> fill_in("Name", with: "Renamed by the first")
      |> click_button("Save")
      |> assert_has("h1", text: "Renamed by the first")

      second
      |> fill_in("Name", with: "Renamed by the second")
      |> click_button("Save")
      |> assert_has("*", text: AshQuick.LiveView.ActionErrors.stale_message())

      # The first write stands; the second never landed.
      reloaded = Ash.reload!(brand, authorize?: false)
      assert reloaded.name == "Renamed by the first"
      assert reloaded.version == 2
    end

    # The same race through a named action that runs atomically. There the lock
    # is a condition inside PostgreSQL's `UPDATE`, not a filter set in memory. A
    # stale save matches no row and gets the same message.
    test "the second editor is told on the atomic path too", ctx do
      %{conn: conn, admin: admin, brand: brand} = ctx

      first = conn |> log_in(admin) |> visit(~p"/test/atomic_brands/#{brand.id}/rename")
      second = conn |> log_in(admin) |> visit(~p"/test/atomic_brands/#{brand.id}/rename")

      first
      |> fill_in("Name", with: "Renamed by the first")
      |> click_button("Save")
      |> assert_has("h1", text: "Renamed by the first")

      second
      |> fill_in("Name", with: "Renamed by the second")
      |> click_button("Save")
      |> assert_has("*", text: AshQuick.LiveView.ActionErrors.stale_message())

      reloaded = Ash.reload!(brand, authorize?: false)
      assert reloaded.name == "Renamed by the first"
      assert reloaded.version == 2
    end

    test "an editor working alone is never blocked", ctx do
      %{conn: conn, admin: admin, brand: brand} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/brands/#{brand.id}/update")
      |> fill_in("Name", with: "Renamed once")
      |> click_button("Save")
      |> assert_has("h1", text: "Renamed once")
      |> refute_has("*", text: AshQuick.LiveView.ActionErrors.stale_message())
    end

    test "is what the declaration switches on, not something updating a record does", ctx do
      %{brand: brand} = ctx

      assert AshQuick.Info.versioning?(Brand)
      refute AshQuick.Info.versioning?(PlainBrand)

      # The same row, held twice and written twice, through the resource that
      # declares no versioning. Both writes land, and the other resource's
      # version counter is untouched.
      held = Ash.get!(PlainBrand, brand.id, authorize?: false)

      Ash.update!(held, %{name: "First through the plain resource"}, authorize?: false)
      Ash.update!(held, %{name: "Second through the plain resource"}, authorize?: false)

      reloaded = Ash.reload!(brand, authorize?: false)
      assert reloaded.name == "Second through the plain resource"
      assert reloaded.version == 1
    end

    test "a write that only touches bookkeeping does not bump the counter", ctx do
      %{admin: admin, brand: brand} = ctx

      # `AshQuick.Versioning` ignores the fields in the `bookkeeping`
      # declaration. A save that changed nothing else leaves the lock alone, so
      # two tabs that only re-saved do not lock each other out.
      Ash.update!(brand, %{name: brand.name}, actor: admin)

      assert Ash.reload!(brand, authorize?: false).version == 1
    end
  end

  describe "a refused save, in the log" do
    # The person is shown why a save failed, so the log is told only what failed
    # (resource, action, field names) and never what was submitted.
    test "names the fields that failed, not the values put in them", ctx do
      %{conn: conn, admin: admin} = ctx
      log_saves_at_debug()
      code = "#{System.unique_integer([:positive])}-not-digits"

      log =
        capture_log([level: :debug], fn ->
          conn
          |> log_in(admin)
          |> visit(~p"/test/digits_only/create")
          |> fill_in("Code", with: code)
          |> click_button("Save")
          |> assert_has(".text-error", text: "is required")
        end)

      assert log =~ "form save on Example.Test.DigitsOnly.create refused: errors on fields"
      assert log =~ "code"
      assert log =~ "name"
      refute log =~ code
      # `capture_log` also catches other async tests, whose AshPhoenix warnings
      # name the `AshPhoenix.FormData.Error` protocol. Only a dumped form struct
      # is a leak.
      refute log =~ ~r/AshPhoenix\.Form(?!Data)/
    end

    test "names a single refused attribute, not its value", ctx do
      %{conn: conn, admin: admin} = ctx
      log_saves_at_debug()
      code = "#{System.unique_integer([:positive])}-not-digits"
      name = "Name #{System.unique_integer([:positive])}"

      log =
        capture_log([level: :debug], fn ->
          conn
          |> log_in(admin)
          |> visit(~p"/test/digits_only/create")
          |> fill_in("Code", with: code)
          |> fill_in("Name", with: name)
          |> click_button("Save")
          |> assert_has(".text-error", text: "must be digits")
        end)

      assert log =~
               "form save on Example.Test.DigitsOnly.create refused: errors on fields code"

      refute log =~ code
      refute log =~ name
      refute log =~ "must be digits"
    end

    test "names the resource of a stale save, not what either editor typed", ctx do
      %{conn: conn, admin: admin, brand: brand} = ctx
      log_saves_at_debug()

      first = conn |> log_in(admin) |> visit(~p"/brands/#{brand.id}/update")
      second = conn |> log_in(admin) |> visit(~p"/brands/#{brand.id}/update")

      first
      |> fill_in("Name", with: "Renamed by the first")
      |> click_button("Save")
      |> assert_has("h1", text: "Renamed by the first")

      log =
        capture_log([level: :debug], fn ->
          second
          |> fill_in("Name", with: "Renamed by the second")
          |> click_button("Save")
          |> assert_has("*", text: AshQuick.LiveView.ActionErrors.stale_message())
        end)

      assert log =~
               "form save on Example.Catalog.Brand.update refused: " <>
                 "the record changed since it was loaded"

      refute log =~ "Renamed by the"
      refute log =~ brand.name
    end

    # The leak this guards against was logged as a `:warning`, which the suite's
    # log level lets through. So the submitted value is checked here too.
    test "says nothing at the test suite's own level", %{conn: conn, admin: admin} do
      code = "#{System.unique_integer([:positive])}-not-digits"

      log =
        capture_log(fn ->
          conn
          |> log_in(admin)
          |> visit(~p"/test/digits_only/create")
          |> fill_in("Code", with: code)
          |> click_button("Save")
          |> assert_has(".text-error", text: "is required")
        end)

      refute log =~ "form save on"
      refute log =~ code
    end
  end

  # Raised for the form's own module only. `config/test.exs` holds the suite at
  # `:warning` and this module is `async`, so a global `:debug` would put every
  # concurrent test's debug output, with its params, into other tests' captures.
  defp log_saves_at_debug do
    Logger.put_module_level(AshQuick.LiveView.FormUtils, :debug)
    on_exit(fn -> Logger.delete_module_level(AshQuick.LiveView.FormUtils) end)
  end

  defp by_sku(sku) do
    Product
    |> Ash.Query.filter(sku == ^sku)
    |> Ash.read_one!(authorize?: false)
  end

  # Sorted, because the caller asserts a list and Postgres returns an unsorted
  # read in any order. `AuditLog` has a `uuid_v7` primary key, so `id: :asc` is
  # write order.
  defp audited_actions(record_id) do
    Example.Accounts.AuditLog
    |> Ash.Query.filter(resource_id == ^record_id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.action_name)
  end
end
