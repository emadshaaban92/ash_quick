defmodule ExampleWeb.RecordEqualsFilterScenarioTest do
  @moduledoc """
  A record row that picks one related record with Equals or Not Equal, as
  "Owner = Ada": built with `AshQuick.FilterText.narrow/4` and opened from
  `AshQuick.FilterText.list_path/2`, or picked in the filter form. It
  filters as Any Of or None Of with that one record, through one belongs_to
  or two, and never by a record the reader may not read.

  Over `Example.Test.RelatedFilter.Item`, in ETS, at
  `/test/record_equals_filter`: its owner, its parent's owner, and its
  tags, a many-to-many, which takes no Equals. `/test/brand_record_filter`
  picks a product's brand through AshPostgres. The tables are shared with
  other async cases, so each test matches names it made unique.
  """
  use ExampleWeb.FeatureCase, async: true

  import ExampleWeb.FilterPicker, only: [picker_id: 2, search_values: 3]

  require Ash.Query

  alias AshQuick.FilterText
  alias AshQuick.LiveView.CustomFilter
  alias Example.Test.RelatedFilter.Item
  alias Example.Test.RelatedFilter.ItemTag
  alias Example.Test.RelatedFilter.Owner
  alias Example.Test.RelatedFilter.Tag
  alias ExampleWeb.PickerDriver

  @page "/test/record_equals_filter"
  @refused "That filter couldn&#39;t be applied to this list"

  describe "a link built by `FilterText`" do
    test "keeps the items whose owner is the one picked, and names it on the chip",
         %{conn: conn, admin: admin} do
      ada = owner(name: unique("Ada"))
      hers = item(owner: ada)
      other = item(owner: owner())
      ownerless = item()

      view = open(conn, admin, narrowed(:owner, :equals, ada.id))

      assert codes(view, [hers, other, ownerless]) == [hers.code]
      assert chips(view) == ["Owner = #{ada.name}"]
      refute Enum.any?(chips(view), &(&1 =~ ada.id))

      view = open(conn, admin, narrowed(:owner, :not_equals, ada.id))

      assert codes(view, [hers, other, ownerless]) == [other.code, ownerless.code]
      assert chips(view) == ["Owner != #{ada.name}"]
      refute Enum.any?(chips(view), &(&1 =~ ada.id))
    end

    test "keeps the items whose parent's owner is the one picked, two hops away",
         %{conn: conn, admin: admin} do
      ada = owner(name: unique("Ada"))
      child = item(parent: item(owner: ada))
      cousin = item(parent: item(owner: owner()))
      orphan = item()

      view = open(conn, admin, narrowed({:parent, :owner}, :equals, ada.id))

      assert codes(view, [child, cousin, orphan]) == [child.code]
      assert chips(view) == ["Parent › Owner = #{ada.name}"]
      refute Enum.any?(chips(view), &(&1 =~ ada.id))

      view = open(conn, admin, narrowed({:parent, :owner}, :not_equals, ada.id))

      assert codes(view, [child, cousin, orphan]) == [cousin.code, orphan.code]
      assert chips(view) == ["Parent › Owner != #{ada.name}"]
    end

    test "never names nor matches an owner the reader may not read",
         %{conn: conn, admin: admin, editor: editor} do
      secret = owner(name: unique("Secret"), hidden: true)
      hers = item(owner: secret)
      other = item(owner: owner())

      view = open(conn, editor, narrowed(:owner, :equals, secret.id))

      assert codes(view, [hers, other]) == []
      assert chips(view) == ["Owner = Unavailable record"]
      refute render(view) =~ secret.name

      # For this reader no item holds it, so Not Equal keeps every item.
      view = open(conn, editor, narrowed(:owner, :not_equals, secret.id))

      assert codes(view, [hers, other]) == [hers.code, other.code]
      assert chips(view) == ["Owner != Unavailable record"]
      refute render(view) =~ secret.name

      view = open(conn, admin, narrowed(:owner, :equals, secret.id))
      assert codes(view, [hers, other]) == [hers.code]
      assert chips(view) == ["Owner = #{secret.name}"]
    end

    test "is dropped on a to-many relationship, saying so", %{conn: conn, admin: admin} do
      red = Ash.Seed.seed!(Tag, %{name: unique("Red")})
      tagged = item(tags: [red])
      other = item()

      {:ok, view, html} =
        live(log_in(conn, admin), FilterText.list_path(@page, narrowed(:tags, :equals, red.id)))

      assert html =~ @refused
      assert codes(view, [tagged, other]) == [tagged.code, other.code]
      assert chips(view) == []
    end

    test "is applied by `FilterText.query/4`", %{admin: admin} do
      ada = owner(name: unique("Ada"))
      hers = item(owner: ada)
      other = item(owner: owner())

      for {field, operator, kept} <- [
            {:owner, :equals, [hers]},
            {:owner, :not_equals, [other]}
          ] do
        text = narrowed(field, operator, ada.id)
        query = Ash.Query.filter(Item, id in ^[hers.id, other.id])

        assert {:ok, query} = FilterText.query(query, text, admin, filterable: [:owner])
        assert query |> Ash.read!(actor: admin) |> Enum.map(& &1.id) == Enum.map(kept, & &1.id)
      end
    end

    test "names the brand by its label and hint, on Postgres", %{conn: conn, admin: admin} do
      name = unique("Acme")
      acme = brand(name: name, actor: admin)
      twin = brand(name: name, actor: admin)
      kept = product(brand: acme, actor: admin)
      dropped = product(brand: twin, actor: admin)

      {:ok, text} = FilterText.narrow(nil, :brand, :equals, acme.id)

      {:ok, view, html} =
        live(log_in(conn, admin), FilterText.list_path("/test/brand_record_filter", text))

      refute html =~ @refused
      assert kept.sku in texts(view, "td")
      refute dropped.sku in texts(view, "td")
      assert chips(view) == ["Brand = #{name} (#{acme.code})"]
    end
  end

  describe "the form" do
    test "offers Equals and Not Equal on a belongs_to, and not on a to-many",
         %{conn: conn, admin: admin} do
      view = open_form(conn, admin)
      uuid = filter_uuid(view)

      for field <- ["owner", "parent.owner"] do
        filter_change(view, "field_name-#{uuid}", field)

        assert texts(view, "select[name='operator-#{uuid}'] option") ==
                 ["=", "!=", "Any Of", "None Of", "Is Empty", "Is Not Empty"]
      end

      filter_change(view, "field_name-#{uuid}", "tags")

      assert texts(view, "select[name='operator-#{uuid}'] option") ==
               ["Any Of", "None Of", "Is Empty", "Is Not Empty"]
    end

    test "picks one owner with =, and keeps the items holding it", %{conn: conn, admin: admin} do
      prefix = unique("Pick")
      ada = owner(name: "#{prefix} Ada")
      bea = owner(name: "#{prefix} Bea")
      hers = item(owner: ada)
      other = item(owner: bea)

      view = open_form(conn, admin)
      uuid = filter_uuid(view)
      filter_change(view, "field_name-#{uuid}", "owner")
      filter_change(view, "operator-#{uuid}", "equals")

      assert search_values(view, uuid, prefix) == ["#{prefix} Ada", "#{prefix} Bea"]
      pick(view, uuid, ada)
      # One record: a second pick takes the first one's place.
      pick(view, uuid, bea)
      assert picked(view, uuid) == ["#{prefix} Bea"]
      pick(view, uuid, ada)
      assert picked(view, uuid) == ["#{prefix} Ada"]

      view |> element("#custom-filter-form") |> render_submit()

      assert applied(view) == [{"owner", "equals", ada.id}]
      assert codes(view, [hers, other]) == [hers.code]
      assert chips(view) == ["Owner = #{prefix} Ada"]

      # The records picked stay picked when the operator changes.
      view = open_form(conn, admin)
      uuid = filter_uuid(view)
      filter_change(view, "field_name-#{uuid}", "parent.owner")
      filter_change(view, "operator-#{uuid}", "not_equals")
      search_values(view, uuid, prefix)
      pick(view, uuid, ada)
      filter_change(view, "operator-#{uuid}", "in")
      assert picked(view, uuid) == ["#{prefix} Ada"]
      filter_change(view, "operator-#{uuid}", "not_equals")
      assert picked(view, uuid) == ["#{prefix} Ada"]

      view |> element("#custom-filter-form") |> render_submit()
      assert applied(view) == [{"parent.owner", "not_equals", ada.id}]
      assert chips(view) == ["Parent › Owner != #{prefix} Ada"]
    end

    test "shows the record a link's = row holds, and a placeholder for an unreadable one",
         %{conn: conn, admin: admin, editor: editor} do
      ada = owner(name: unique("Ada"))
      secret = owner(name: unique("Secret"), hidden: true)

      for {actor, owner, shown} <- [
            {admin, ada, ada.name},
            {editor, secret, "Unavailable record"}
          ] do
        text = narrowed(:owner, :equals, owner.id)

        {:ok, view, _html} =
          live(
            log_in(conn, actor),
            FilterText.list_path(@page, text) <> "&show_custom_filter=true"
          )

        uuid = filter_uuid(view)
        assert picked(view, uuid) == [shown]
        refute render(view) =~ secret.name
      end
    end
  end

  defp narrowed(field, operator, id) do
    {:ok, text} = FilterText.narrow(nil, field, operator, id)
    text
  end

  defp open(conn, actor, text) do
    {:ok, view, html} = live(log_in(conn, actor), FilterText.list_path(@page, text))
    refute html =~ @refused
    view
  end

  defp open_form(conn, actor) do
    {:ok, view, _html} = live(log_in(conn, actor), "#{@page}?show_custom_filter=true")
    view
  end

  # The codes of `items` the list shows, in their order.
  defp codes(view, items) do
    cells = texts(view, "td")
    for item <- items, item.code in cells, do: item.code
  end

  defp pick(view, uuid, owner) do
    id = picker_id(view, uuid)
    PickerDriver.search(view, id, owner.name)
    PickerDriver.pick(view, id, value: owner.id)
  end

  defp picked(view, uuid), do: PickerDriver.picked(view, picker_id(view, uuid))

  defp owner(attrs \\ []) do
    Ash.Seed.seed!(Owner, Map.merge(%{name: unique("Owner")}, Map.new(attrs)))
  end

  defp item(attrs \\ []) do
    {owner, attrs} = Keyword.pop(attrs, :owner)
    {parent, attrs} = Keyword.pop(attrs, :parent)
    {tags, attrs} = Keyword.pop(attrs, :tags, [])

    ids = %{owner_id: owner && owner.id, parent_id: parent && parent.id}

    item =
      Ash.Seed.seed!(Item, %{code: unique("RE")} |> Map.merge(ids) |> Map.merge(Map.new(attrs)))

    for tag <- tags, do: Ash.Seed.seed!(ItemTag, %{item_id: item.id, tag_id: tag.id})
    item
  end

  # The rows the URL the form just applied carries, as written there.
  defp applied(view) do
    render(view)
    %URI{query: query} = view |> assert_patch() |> URI.parse()
    %{"custom_filter" => encoded} = URI.decode_query(query)

    for leaf <- encoded |> CustomFilter.from_string() |> CustomFilter.applied_leaves(),
        do: {leaf.field_name, leaf.operator, leaf.value}
  end

  defp filter_uuid(view) do
    [name] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("select[name^='field_name-']")
      |> LazyHTML.attribute("name")

    String.replace_prefix(name, "field_name-", "")
  end

  defp filter_change(view, name, value) do
    view
    |> element("#custom-filter-form")
    |> render_change(%{"_target" => [name], name => value})
  end

  # Each chip's words, spaces collapsed, without its ✕.
  defp chips(view) do
    view
    |> texts("[data-filter-chip] > span[id$='-text']")
    |> Enum.map(&String.replace(&1, ~r/\s+/, " "))
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
