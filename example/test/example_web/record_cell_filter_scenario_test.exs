defmodule ExampleWeb.RecordCellFilterScenarioTest do
  @moduledoc """
  The filter menu of a cell whose column shows related records themselves,
  where `filterable:` names that relationship alone: its entries add the
  record row the filter form's picker adds, so the chip and the list read
  it as they read the form's: a belongs_to cell's record by Equals or Not
  Equal, and a to-many cell's records each by Any Of.

  Over `Example.Test.RelatedFilter.Item`, in ETS, at
  `/test/record_cell_filter`. The tables are shared with other async cases,
  so each test starts from a filter on codes it made unique.
  """
  use ExampleWeb.FeatureCase, async: true

  alias AshQuick.LiveView.CellFilter
  alias AshQuick.LiveView.CustomFilter
  alias Example.Test.RelatedFilter.Item
  alias Example.Test.RelatedFilter.ItemTag
  alias Example.Test.RelatedFilter.Locked
  alias Example.Test.RelatedFilter.Owner
  alias Example.Test.RelatedFilter.Tag

  @refused "That filter couldn&#39;t be applied to this list"

  setup %{conn: conn} do
    {:ok, conn: conn, prefix: unique("RC")}
  end

  describe "a belongs_to column" do
    test "filters the list by the cell's record, as the form's picker does", %{
      conn: conn,
      admin: admin,
      prefix: prefix
    } do
      ada = owner(name: unique("Ada"))
      kept = item(prefix, owner: ada)
      dropped = item(prefix, owner: owner())
      view = items(conn, admin, prefix)

      open_menu(view, kept, "owner")

      assert entries(view, kept, "owner") == [
               "Filter by this record #{ada.name}",
               "Filter out this record #{ada.name}"
             ]

      path = pick(view, kept, "owner", "Filter by this record")

      assert applied(path) == [
               {"code", "starts_with", prefix},
               {"owner", "equals", ada.id}
             ]

      cells = texts(view, "td")
      assert kept.code in cells
      refute dropped.code in cells
      assert chips(view) == ["Code starts with #{prefix}", "Owner = #{ada.name}"]
      refute render(view) =~ @refused
    end

    test "filters the cell's record out", %{conn: conn, admin: admin, prefix: prefix} do
      ada = owner()
      out = item(prefix, owner: ada)
      kept = item(prefix, owner: owner())
      unowned = item(prefix)
      view = items(conn, admin, prefix)

      path = pick(view, out, "owner", "Filter out this record")

      assert applied(path) == [
               {"code", "starts_with", prefix},
               {"owner", "not_equals", ada.id}
             ]

      cells = texts(view, "td")
      refute out.code in cells
      assert kept.code in cells
      # Not Equal keeps a row with no owner at all, as the form's row does.
      assert unowned.code in cells
      assert chips(view) == ["Code starts with #{prefix}", "Owner != #{ada.name}"]
    end

    # The row is the form's own, so the filter does not hold it twice.
    test "adds nothing when the filter holds the form's row already", %{
      conn: conn,
      admin: admin,
      prefix: prefix
    } do
      ada = owner()
      record = item(prefix, owner: ada)

      filter =
        encode_filter([
          row("code", "starts_with", prefix),
          row("owner", "equals", ada.id)
        ])

      {:ok, view, _html} =
        live(log_in(conn, admin), "/test/record_cell_filter?custom_filter=#{filter}")

      assert chips(view) == ["Code starts with #{prefix}", "Owner = #{ada.name}"]

      path = pick(view, record, "owner", "Filter by this record")

      assert applied(path) == [{"code", "starts_with", prefix}, {"owner", "equals", ada.id}]
      assert chips(view) == ["Code starts with #{prefix}", "Owner = #{ada.name}"]
    end

    test "offers Is Empty on an empty cell, where the form offers it", %{
      conn: conn,
      admin: admin,
      prefix: prefix
    } do
      unowned = item(prefix)
      owned = item(prefix, owner: owner())
      view = items(conn, admin, prefix)

      open_menu(view, unowned, "owner")
      assert entries(view, unowned, "owner") == ["Filter by empty", "Filter out empty"]

      path = pick(view, unowned, "owner", "Filter by empty")
      assert [_code, {"owner", "is_nil", _value}] = applied(path)

      cells = texts(view, "td")
      assert unowned.code in cells
      refute owned.code in cells
      assert chips(view) == ["Code starts with #{prefix}", "Owner is empty"]
    end

    # An owner the reader may not read is no record of the cell, which shows
    # it empty, and Is Empty runs as `not exists`, which keeps its row too.
    test "reads an owner the reader may not read as empty", %{
      conn: conn,
      editor: editor,
      prefix: prefix
    } do
      hidden = item(prefix, owner: owner(hidden: true))
      shown = item(prefix, owner: owner())
      view = items(conn, editor, prefix)

      open_menu(view, hidden, "owner")
      assert entries(view, hidden, "owner") == ["Filter by empty", "Filter out empty"]

      pick(view, hidden, "owner", "Filter by empty")

      cells = texts(view, "td")
      assert hidden.code in cells
      refute shown.code in cells
    end

    # Every product has a brand, so the form offers no Is Empty on it, and a
    # cell with none offers nothing either.
    test "offers nothing on an empty cell where the form offers no Is Empty" do
      [brand] =
        Example.Catalog.Product
        |> AshQuick.LiveView.CustomFilter.filterable_fields([:brand])

      [owner] = CustomFilter.filterable_fields(Item, [:owner])

      assert CellFilter.choices(brand, nil, "Etc/UTC") == []
      assert [_by, _out] = CellFilter.choices(owner, nil, "Etc/UTC")
    end

    test "is offered on a column drawn by a widget", %{conn: conn, admin: admin, prefix: prefix} do
      steward = owner()
      record = item(prefix, steward: steward)
      other = item(prefix, steward: owner())
      view = items(conn, admin, prefix)

      assert has_element?(view, menu(record, "steward") <> " [data-menu-trigger]")
      assert has_element?(view, ~s(tr[id="#{record.id}"] [data-steward]), steward.name)

      path = pick(view, record, "steward", "Filter by this record")
      assert List.last(applied(path)) == {"steward", "equals", steward.id}

      cells = texts(view, "td")
      assert record.code in cells
      refute other.code in cells
    end
  end

  describe "a to-many column" do
    test "offers each of a many-to-many cell's records", %{
      conn: conn,
      admin: admin,
      prefix: prefix
    } do
      red = tag(name: unique("Red"), code: "R1")
      blue = tag(name: unique("Blue"))
      record = item(prefix, tags: [red, blue])
      other = item(prefix, tags: [blue])
      view = items(conn, admin, prefix)

      open_menu(view, record, "tags")

      assert Enum.sort(entries(view, record, "tags")) ==
               Enum.sort(["Has #{red.name} (R1)", "Has #{blue.name}"])

      path = pick(view, record, "tags", "Has #{red.name}")
      assert List.last(applied(path)) == {"tags", "in", [red.id]}

      cells = texts(view, "td")
      assert record.code in cells
      refute other.code in cells
      assert chips(view) == ["Code starts with #{prefix}", "Tags is any of #{red.name} (R1)"]
    end

    test "offers each of a has-many cell's records", %{conn: conn, admin: admin, prefix: prefix} do
      parent = item(prefix)
      child = item(prefix, parent: parent)
      view = items(conn, admin, prefix)

      open_menu(view, parent, "children")
      assert entries(view, parent, "children") == ["Has #{child.code}"]

      path = pick(view, parent, "children", "Has #{child.code}")
      assert List.last(applied(path)) == {"children", "in", [child.id]}

      # The child's code is still drawn in its parent's cell.
      assert has_element?(view, ~s(tr[id="#{parent.id}"]))
      refute has_element?(view, ~s(tr[id="#{child.id}"]))
    end

    test "offers no record the reader may not read", %{conn: conn, editor: editor, prefix: prefix} do
      shown = tag()
      hidden = tag(hidden: true)
      record = item(prefix, tags: [shown, hidden])
      view = items(conn, editor, prefix)

      open_menu(view, record, "tags")
      assert entries(view, record, "tags") == ["Has #{shown.name}"]
    end

    test "offers Is Empty on an empty cell", %{conn: conn, admin: admin, prefix: prefix} do
      untagged = item(prefix)
      tagged = item(prefix, tags: [tag()])
      view = items(conn, admin, prefix)

      open_menu(view, untagged, "tags")
      assert entries(view, untagged, "tags") == ["Filter by empty", "Filter out empty"]

      pick(view, untagged, "tags", "Filter out empty")

      cells = texts(view, "td")
      refute untagged.code in cells
      assert tagged.code in cells
      assert chips(view) == ["Code starts with #{prefix}", "Tags is not empty"]
    end
  end

  describe "a column the filter does not offer" do
    test "has no menu when filterable: leaves the relationship out", %{
      conn: conn,
      admin: admin,
      prefix: prefix
    } do
      item(prefix, owner: owner(), vault: vault())
      view = items(conn, admin, prefix)

      assert has_element?(view, "[data-cell-filter='owner']")
      refute has_element?(view, "[data-cell-filter='vault']")
    end

    # An editor may not read locked records at all, so the form offers no
    # row picking them, and the column no menu.
    test "has no menu on records the reader may not read", %{
      conn: conn,
      admin: admin,
      editor: editor,
      prefix: prefix
    } do
      record = item(prefix, locked: Ash.Seed.seed!(Locked, %{name: unique("Locked")}))

      assert has_element?(items(conn, admin, prefix), menu(record, "locked"))
      editor_view = items(conn, editor, prefix)
      refute has_element?(editor_view, "[data-cell-filter='locked']")

      # The editor's cell is empty either way. Only a column with a menu makes
      # its cells focusable: code, owner, steward, tags and children.
      assert length(texts(editor_view, ~s(tr[id="#{record.id}"] td[tabindex="-1"]))) == 5
    end
  end

  # The items whose codes start with `prefix`, filtered so by a link.
  defp items(conn, actor, prefix) do
    filter = encode_filter([row("code", "starts_with", prefix)])

    {:ok, view, _html} =
      live(log_in(conn, actor), "/test/record_cell_filter?custom_filter=#{filter}")

    view
  end

  defp owner(attrs \\ []),
    do: Ash.Seed.seed!(Owner, Map.merge(%{name: unique("Owner")}, Map.new(attrs)))

  defp tag(attrs \\ []),
    do: Ash.Seed.seed!(Tag, Map.merge(%{name: unique("Tag")}, Map.new(attrs)))

  defp vault,
    do: Ash.Seed.seed!(Example.Test.RelatedFilter.Vault, %{name: unique("Vault")})

  defp item(prefix, attrs \\ []) do
    {tags, attrs} = Keyword.pop(attrs, :tags, [])

    ids =
      for {name, record} <- attrs, into: %{}, do: {:"#{name}_id", record.id}

    item = Ash.Seed.seed!(Item, Map.put(ids, :code, unique(prefix)))
    for tag <- tags, do: Ash.Seed.seed!(ItemTag, %{item_id: item.id, tag_id: tag.id})
    item
  end

  defp row(field, operator, value),
    do: %{"field_name" => field, "operator" => operator, "value" => value}

  defp menu(record, column), do: ~s(tr[id="#{record.id}"] [data-cell-filter="#{column}"])

  defp open_menu(view, record, column) do
    view |> element(menu(record, column) <> " [data-menu-trigger]") |> render_click()
  end

  defp entries(view, record, column), do: texts(view, menu(record, column) <> " li")

  # The page's path once the entry whose words start with `words` is picked.
  defp pick(view, record, column, words) do
    open_menu(view, record, column)

    view
    |> element(menu(record, column) <> " button[role='menuitem']", ~r/^\s*#{Regex.escape(words)}/)
    |> render_click()

    assert_patch(view)
  end

  defp applied(path) do
    %{"custom_filter" => encoded} =
      path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    encoded
    |> CustomFilter.from_string()
    |> CustomFilter.leaves()
    |> Enum.map(&{&1.field_name, &1.operator, &1.value})
  end

  defp encode_filter(rows) do
    %{"operator" => "and", "children" => rows}
    |> JSON.encode!()
    |> :base64.encode()
    |> URI.encode_www_form()
  end

  defp chips(view), do: texts(view, "[data-filter-chip] > span[id$='-text']")

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim() |> String.replace(~r/\s+/, " ")))
  end
end
