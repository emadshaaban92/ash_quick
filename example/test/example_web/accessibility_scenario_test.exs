defmodule ExampleWeb.AccessibilityScenarioTest do
  @moduledoc """
  What a keyboard and a screen reader get from AshQuick's own markup.

  Every input, select and button in the filter form and on a details page has
  a name, and an input refused on save points at the error drawn under it.
  Every dropdown is a menu button: a `<button>` saying it opens a menu and
  whether it is open, over a `role="menu"` of `menuitem`s. Every modal is a
  `<dialog>` its hook opens with `showModal()`.

  The keys themselves (↓, ↑, Home, End, Escape) and the dialog's focus are the
  hooks' work, which LiveViewTest does not run; what is checked here is the
  markup they work on.

  A control is named here as a browser names it: by `aria-label`,
  `aria-labelledby`, a `<label>` that holds it or names its id, or, for a
  button or a link, its text.
  """
  use ExampleWeb.FeatureCase, async: true

  import ExampleWeb.FilterPicker, only: [picker_id: 2]

  describe "the filter form" do
    setup %{conn: conn, admin: admin} do
      {:ok, conn: log_in(conn, admin)}
    end

    test "names every control, in a nested group too", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/test/filter_fields?show_custom_filter=true")
      ["operator-" <> group | _] = attribute(view, "select[name^='operator-']", "name")

      view
      |> element("#custom-filter-form button[phx-value-uuid='#{group}'][phx-value-nested='true']")
      |> render_click()

      assert unnamed(view, "#custom-filter-form") == []

      assert names(view, "#custom-filter-form select[name^='operator-']") ==
               ["Match", "Operator", "Match", "Operator"]

      assert names(view, "#custom-filter-form select[name^='field_name-']") == ["Field", "Field"]

      assert names(view, "#custom-filter-form button.btn-error") ==
               ["Remove filter", "Remove group", "Remove filter"]
    end

    # Each value input a field or an operator draws: text, a timestamp, a
    # day, a boolean, a fixed set, and the typed and picked lists.
    test "names the value input every field and operator draws", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/test/filter_fields?show_custom_filter=true")
      [uuid] = attribute(view, "select[name^='field_name-']", "name")
      uuid = String.replace_prefix(uuid, "field_name-", "")

      for {field, operator} <- [
            {"code", "equals"},
            {"code", "in"},
            {"stamped_at", "gt"},
            {"stamped_at", "on"},
            {"salary", "gt"},
            {"active", "equals"},
            {"stage", "equals"}
          ] do
        filter_change(view, "field_name-#{uuid}", field)
        filter_change(view, "operator-#{uuid}", operator)

        assert names(view, "#custom-filter-form [name='value-#{uuid}']") == ["Value"],
               "#{field} #{operator}"

        assert unnamed(view, "#custom-filter-form") == [], "#{field} #{operator}"
      end

      filter_change(view, "field_name-#{uuid}", "stage")
      filter_change(view, "operator-#{uuid}", "in")

      assert attribute(view, "##{picker_id(view, uuid)} [role=combobox]", "aria-label") ==
               ["Value"]
    end
  end

  describe "a map row" do
    setup %{conn: conn, admin: admin} do
      {:ok, conn: log_in(conn, admin)}
    end

    test "names its key input", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/audit_logs?show_custom_filter=true")
      [uuid] = attribute(view, "select[name^='field_name-']", "name")
      uuid = String.replace_prefix(uuid, "field_name-", "")

      filter_change(view, "field_name-#{uuid}", "changes")

      assert names(view, "#custom-filter-form [name='path-#{uuid}']") == ["Key"]
      assert unnamed(view, "#custom-filter-form") == []
    end
  end

  describe "a details page" do
    test "names its back link and its More actions button", %{conn: conn, admin: admin} do
      product = product(name: "Named tent", actor: admin)
      {:ok, view, _html} = conn |> log_in(admin) |> live("/products/#{product.id}")

      assert names(view, "section a:has(.hero-arrow-left)") == ["Back to list"]
      assert names(view, "#details-more-actions-dropdown [data-menu-trigger]") == ["More actions"]
      assert_menu(view, "details-more-actions-dropdown")
    end
  end

  describe "a refused save" do
    test "ties each input's errors to it", %{conn: conn, admin: admin} do
      conn
      |> log_in(admin)
      |> visit(~p"/test/digits_only/create")
      |> fill_in("Code", with: "12ab")
      |> click_button("Save")
      |> assert_has(".text-error", text: "must be digits")
      |> unwrap(fn view ->
        html = view |> render() |> LazyHTML.from_fragment()
        invalid = LazyHTML.query(html, "[aria-invalid='true']")

        assert Enum.count(invalid) == 2

        for input <- invalid do
          [errors_id] = LazyHTML.attribute(input, "aria-describedby")
          errors = LazyHTML.query(html, "##{errors_id} p.text-error")

          assert Enum.count(errors) == 1, errors_id
        end

        send(self(), {:errors, texts(view, "[id$='-errors'] p.text-error")})
        render(view)
      end)

      assert_received {:errors, errors}
      assert Enum.sort(errors) == ["is required", "must be digits"]
    end
  end

  describe "a list's menus" do
    setup %{conn: conn, admin: admin} do
      product = product(name: "Menu tent", actor: admin)
      {:ok, view, _html} = conn |> log_in(admin) |> live("/products")
      %{view: view, product: product}
    end

    test "are menu buttons, a row's once its entries arrive", %{view: view, product: product} do
      row = "#{product.id}-row-actions-dropdown"
      view |> element("##{row} [data-menu-trigger]") |> render_click()

      assert_menu(view, row)
      assert names(view, "##{row} [data-menu-trigger]") == ["Row actions"]
      assert names(view, "##{row} [role='menuitem']") |> Enum.member?("Update")
      assert_menu(view, "export-menu")
    end

    # A row holds its button alone until its menu is opened: a shut box in
    # every row would add its weight to each of them.
    test "a row's box is drawn in one row, the one opened last", ctx do
      %{conn: conn, product: product, admin: admin} = ctx
      other = product(name: "Menu lamp", actor: admin)
      {:ok, view, _html} = conn |> log_in(admin) |> live("/products")
      boxes = "[id$='-row-actions-dropdown'] [data-menu-content]"
      controls = "[id$='-row-actions-dropdown'] [data-menu-trigger][aria-controls]"

      refute has_element?(view, boxes)
      refute has_element?(view, controls)

      for record <- [product, other] do
        row = "#{record.id}-row-actions-dropdown"
        view |> element("##{row} [data-menu-trigger]") |> render_click()
        html = view |> render() |> LazyHTML.from_fragment()

        assert html |> LazyHTML.query(boxes) |> LazyHTML.attribute("id") == ["#{row}-content"]

        assert html |> LazyHTML.query(controls) |> LazyHTML.attribute("id") ==
                 ["#{row}-trigger"]
      end
    end

    test "a row's with nothing to offer says so", %{conn: conn, viewer: viewer, product: product} do
      {:ok, view, _html} = conn |> log_in(viewer) |> live("/products")
      row = "#{product.id}-row-actions-dropdown"
      view |> element("##{row} [data-menu-trigger]") |> render_click()

      assert_menu(view, row)

      assert has_element?(
               view,
               "##{row} [role='menuitem'][aria-disabled='true']",
               "No actions available"
             )
    end

    test "a cell's, once opened", %{view: view, product: product} do
      cell = "#{product.id}-cell-filter-name"
      view |> element(~s([id="#{cell}"] [data-menu-trigger])) |> render_click()

      assert_menu(view, cell)
      assert names(view, ~s([id="#{cell}"] [data-menu-trigger])) == ["Filter by this cell"]
    end

    # A page holds a menu per row and per filterable cell, so they share one
    # hook on the list's section rather than mounting one each.
    test "share one hook", %{view: view} do
      html = view |> render() |> LazyHTML.from_fragment()

      assert html |> LazyHTML.query("[data-menu]") |> Enum.count() > 1

      assert html
             |> LazyHTML.query("[data-menu][phx-hook], [data-menu] [phx-hook]")
             |> Enum.empty?()

      assert html |> LazyHTML.query("section:has([data-menu])") |> LazyHTML.attribute("phx-hook") ==
               ["AshQuick.LiveView.Components.Menu.Menus"]
    end

    # Tabbing to a trigger must not open its menu or ask the server for its
    # entries. Only a click opens one.
    test "open on a click, not on focus", %{view: view} do
      refute view |> render() |> String.contains?("phx-focus")
    end
  end

  describe "a list's row checkboxes" do
    setup %{conn: conn, admin: admin} do
      {:ok, conn: log_in(conn, admin)}
    end

    # The label is a calculation the list draws no column for, so this is the
    # list loading it for the checkboxes alone.
    test "are named after their records", %{conn: conn} do
      tent = named_row(code: "A1", name: "Ridge tent")
      stove = named_row(code: "A2", name: "Camp stove")
      {:ok, view, _html} = live(conn, "/test/named_rows")

      assert names(view, "#select_row_#{tent.id}") == ["Select Ridge tent"]
      assert names(view, "#select_row_#{stove.id}") == ["Select Camp stove"]
      assert names(view, "#select_row_all") == ["Select all rows"]
    end

    test "fall back to the id for a record with no label", %{conn: conn} do
      unnamed = named_row(code: "B1")
      {:ok, view, _html} = live(conn, "/test/named_rows")

      assert names(view, "#select_row_#{unnamed.id}") == ["Select #{unnamed.id}"]
    end

    test "fall back to the id for a label a field policy withholds", %{conn: conn} do
      private = named_row(code: "C1", name: "Hidden name", private: true)
      {:ok, view, _html} = live(conn, "/test/named_rows")

      assert names(view, "#select_row_#{private.id}") == ["Select #{private.id}"]
      refute render(view) =~ "Hidden name"
    end

    # A count held per tenant cannot be loaded for a reader with no tenant. The
    # list skips it, as it would the column, and the read does not fail.
    test "fall back to the id for a label the reader's tenant cannot load", %{conn: conn} do
      counted =
        Example.Test.NamedRows.Counted
        |> Ash.Changeset.for_create(:create, %{code: "D1"})
        |> Ash.create!(authorize?: false)

      {:ok, view, _html} = live(conn, "/test/named_rows_counted")

      assert names(view, "#select_row_#{counted.id}") == ["Select #{counted.id}"]
    end

    # A sensitive label reads as the same mark on every row, which tells no
    # two checkboxes apart.
    test "fall back to the id for a sensitive label", %{conn: conn} do
      secret =
        Example.Test.Secrets
        |> Ash.Changeset.for_create(:create, %{code: "S1", pin: "pin-4321-zq"})
        |> Ash.create!(authorize?: false)

      {:ok, view, _html} = live(conn, "/test/secrets")

      assert names(view, "#select_row_#{secret.id}") == ["Select #{secret.id}"]
      refute render(view) =~ "pin-4321-zq"
    end
  end

  describe "a modal" do
    test "is a dialog its hook opens as a modal", %{conn: conn, admin: admin} do
      {:ok, view, _html} = conn |> log_in(admin) |> live("/products?show_custom_filter=true")
      html = view |> render() |> LazyHTML.from_fragment()
      dialog = LazyHTML.query(html, "dialog#ash-quick-filter-modal")

      assert LazyHTML.attribute(dialog, "phx-hook") ==
               ["AshQuick.LiveView.Components.ActionModal.ActionModal"]

      [mounted] = LazyHTML.attribute(dialog, "phx-mounted")
      assert mounted =~ "ignore_attrs"
      assert mounted =~ "open"
    end
  end

  describe "a flash raised while the modal is open" do
    # The host's flash sits under the modal's backdrop, inert, so the modal
    # draws it itself, as an alert a screen reader reads out.
    test "is shown in the modal as an alert", %{conn: conn, admin: admin} do
      conn
      |> log_in(admin)
      |> visit(~p"/test/digits_only/create?action=quick")
      |> fill_in("Code", with: "123")
      |> fill_in("Name", with: "Digits")
      |> click_button("Save")
      |> assert_has("dialog [role='alert']", text: "Ref: must match ~r/^[A-Z]+$/")
      |> assert_has("dialog [role='alert'] button[aria-label='Dismiss']")
    end

    # A link that opens the filter modal on a filter the list refuses.
    test "is shown in the filter modal too", %{conn: conn, admin: admin} do
      filter =
        encode_filter([%{"field_name" => "pin", "operator" => "starts_with", "value" => "pin-4"}])

      {:ok, view, _html} =
        conn
        |> log_in(admin)
        |> live("/test/secrets?show_custom_filter=true&custom_filter=#{filter}")

      assert has_element?(
               view,
               "dialog#ash-quick-filter-modal [role='alert']",
               "That filter couldn't be applied to this list"
             )
    end

    # Dismissing it re-renders the modal, which must not hand the filter
    # form the URL's filter again over the rows being edited.
    test "is dismissed in the filter modal without dropping the rows added", %{
      conn: conn,
      admin: admin
    } do
      filter =
        encode_filter([%{"field_name" => "pin", "operator" => "starts_with", "value" => "pin-4"}])

      {:ok, view, _html} =
        conn
        |> log_in(admin)
        |> live("/test/secrets?show_custom_filter=true&custom_filter=#{filter}")

      assert filter_rows(view) == 1
      view |> element("#custom-filter-form button[phx-value-nested='false']") |> render_click()
      assert filter_rows(view) == 2

      view
      |> element("dialog#ash-quick-filter-modal [role='alert'] button[aria-label='Dismiss']")
      |> render_click()

      refute has_element?(view, "dialog#ash-quick-filter-modal [role='alert']")
      assert filter_rows(view) == 2
    end
  end

  defp filter_rows(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#custom-filter-form select[name^='field_name-']")
    |> Enum.count()
  end

  defp encode_filter(rows) do
    %{"operator" => "and", "children" => rows}
    |> JSON.encode!()
    |> :base64.encode()
    |> URI.encode_www_form()
  end

  # A menu button: a button over the list it opens, shut, whose entries are
  # reached by the arrow keys rather than Tab.
  defp assert_menu(view, id) do
    html = view |> render() |> LazyHTML.from_fragment()
    trigger = LazyHTML.query(html, ~s([id="#{id}"] > button[data-menu-trigger]))

    assert LazyHTML.attribute(trigger, "aria-haspopup") == ["menu"]
    assert LazyHTML.attribute(trigger, "aria-expanded") == ["false"]
    assert LazyHTML.attribute(trigger, "aria-controls") == ["#{id}-content"]

    menu = LazyHTML.query(html, ~s([id="#{id}-content"]))
    assert LazyHTML.attribute(menu, "role") == ["menu"]
    assert LazyHTML.attribute(menu, "aria-labelledby") == ["#{id}-trigger"]

    items = LazyHTML.query(menu, "[role='menuitem']")
    assert Enum.count(items) > 0

    for item <- items, LazyHTML.attribute(item, "aria-disabled") != ["true"] do
      assert LazyHTML.attribute(item, "tabindex") == ["-1"]
    end

    for li <- LazyHTML.query(menu, "li"), do: assert(LazyHTML.attribute(li, "role") == ["none"])
  end

  defp named_row(attrs) do
    Example.Test.NamedRows
    |> Ash.Changeset.for_create(:create, Map.new(attrs))
    |> Ash.create!(authorize?: false)
  end

  # The name a browser gives each control the selector matches.
  defp names(view, selector) do
    html = view |> render() |> LazyHTML.from_fragment()
    html |> LazyHTML.query(selector) |> Enum.map(&name(&1, html))
  end

  # The controls under `scope` a browser would give no name: what a screen
  # reader would announce as only "button" or "edit text".
  defp unnamed(view, scope) do
    html = view |> render() |> LazyHTML.from_fragment()

    html
    |> LazyHTML.query(
      "#{scope} select, #{scope} textarea, #{scope} button, " <>
        "#{scope} input:not([type='hidden'])"
    )
    |> Enum.filter(&(name(&1, html) in [nil, ""]))
    |> Enum.map(&LazyHTML.to_html/1)
  end

  defp name(node, html) do
    cond do
      (label = first(node, "aria-label")) != nil ->
        label

      (ids = first(node, "aria-labelledby")) != nil ->
        ids
        |> String.split()
        |> Enum.map_join(" ", &(html |> LazyHTML.query("##{&1}") |> LazyHTML.text()))
        |> String.trim()

      (id = first(node, "id")) != nil and
          Enum.any?(LazyHTML.query(html, "label[for='#{id}']")) ->
        html |> LazyHTML.query("label[for='#{id}']") |> LazyHTML.text() |> String.trim()

      LazyHTML.tag(node) == ["button"] or LazyHTML.tag(node) == ["a"] ->
        node |> LazyHTML.text() |> String.trim()

      true ->
        nil
    end
  end

  defp first(node, attribute), do: node |> LazyHTML.attribute(attribute) |> List.first()

  defp filter_change(view, name, value) do
    view
    |> element("#custom-filter-form")
    |> render_change(%{"_target" => [name], name => value})
  end

  defp attribute(view, selector, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
