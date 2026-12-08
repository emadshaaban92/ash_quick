defmodule ExampleWeb.SavedFilterScenarioTest do
  @moduledoc """
  Saved filters on a list: a reader saves the filter applied under a name,
  ticks it in the Filter menu beside the predefined ones, renames it and
  deletes it. `Example.Accounts.SavedFilter` is the store, as the generator
  wrote it: a person reads and changes only what they saved.

  `Example.Test.FilterFields` holds the rows, in ETS, shared with other
  async cases, so each test matches codes it made unique.
  """
  use ExampleWeb.FeatureCase, async: true

  alias Example.Accounts.SavedFilter
  alias Example.Test.FilterFields

  @list "/test/saved_filters"
  @narrow "/test/saved_filters_narrow"

  @products "Example.Catalog.Product"
  @unavailable "A filter in that link isn&#39;t available, so it was ignored."
  @not_yours "That saved filter isn&#39;t available."

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  describe "saving the applied filter" do
    test "save it, tick it on a fresh page, untick it, rename it, delete it", %{conn: conn} do
      prefix = unique("SF")
      kept = filter_field(code: "#{prefix}-kept")
      other = filter_field(code: "x#{prefix}-other")

      {:ok, view, _html} = live(conn, filtered(@list, [row("code", "starts_with", prefix)]))
      save_as(view, "  Kept   ones ")

      assert render(view) =~ "Filter saved as “Kept ones”."
      refute has_element?(view, "#ash-quick-saved-filter-modal")
      assert menu(view) == ["Active only", "Kept ones"]
      [id] = saved_ids(view)

      # The saved filter takes the custom one's place, on the same rows.
      assert_patched(view, @list <> "?selected_filters=#{id}")
      assert chips(view) == ["Kept ones"]
      assert codes(view, prefix) == [kept.code]
      refute has_element?(view, "#ash-quick-save-filter-button")

      # A fresh page with only the saved filter ticked.
      {:ok, view, _html} = live(conn, @list)
      assert other.code in codes(view)
      assert chips(view) == []

      tick(view, id)
      assert codes(view, prefix) == [kept.code]
      assert chips(view) == ["Kept ones"]
      assert chip_titles(view) == ["Code starts with #{prefix}"]
      assert ticked?(view, id)
      assert_patched(view, @list <> "?selected_filters=#{id}")

      untick_chip(view, id)
      assert kept.code in codes(view) and other.code in codes(view)
      assert chips(view) == []
      refute ticked?(view, id)

      tick(view, id)
      view |> element("[data-saved-filter='#{id}'] [data-rename-saved-filter]") |> render_click()
      view |> element("#ash-quick-rename-filter-form") |> render_submit(%{"name" => "Only kept"})

      assert render(view) =~ "Saved filter renamed to “Only kept”."
      refute has_element?(view, "#ash-quick-saved-filter-modal")
      assert menu(view) == ["Active only", "Only kept"]
      assert chips(view) == ["Only kept"]
      assert codes(view, prefix) == [kept.code]

      view |> element("[data-saved-filter='#{id}'] [data-delete-saved-filter]") |> render_click()
      assert view |> element("#ash-quick-delete-filter-form") |> render() =~ "Delete “Only kept”?"
      view |> element("#ash-quick-delete-filter-form") |> render_submit()

      assert render(view) =~ "Saved filter “Only kept” was deleted."
      assert menu(view) == ["Active only"]
      assert chips(view) == []
      assert kept.code in codes(view) and other.code in codes(view)
      assert stored() == []
    end

    test "the row holds the filter as the link carries it, its resource and its page",
         %{conn: conn, admin: admin} do
      rows = [row("code", "starts_with", unique("SF"))]
      {:ok, view, _html} = live(conn, filtered(@list, rows))
      [href | _] = attribute(view, "th a[href*='custom_filter=']", "href")
      save_as(view, "As linked")

      assert [saved] = stored()
      assert saved.owner_id == admin.id
      assert saved.resource == "Example.Test.FilterFields"
      assert saved.context == %{"quick_view" => "Example.Test.SavedFiltersLive.Quick"}

      %URI{query: query} = URI.parse(href)
      assert saved.filter == URI.decode_query(query)["custom_filter"]
    end

    test "is offered beside the chips of a custom filter, and nowhere else",
         %{conn: conn, admin: admin} do
      mine = saved(admin, "Mine", [row("code", "equals", "a")])

      # A predefined and a saved filter have chips, and nothing to save.
      {:ok, view, _html} =
        live(conn, @list <> "?show_custom_filter=true&selected_filters=active,#{mine.id}")

      assert chips(view) == ["Active only", "Mine"]
      assert has_element?(view, "#ash-quick-filter-modal")
      refute has_element?(view, "#ash-quick-save-filter-button")

      {:ok, filtering, _html} =
        live(conn, filtered(@list, [row("code", "equals", "a")]) <> "&show_custom_filter=true")

      assert has_element?(filtering, "#ash-quick-filter-chips #ash-quick-save-filter-button")
      refute has_element?(filtering, "#ash-quick-filter-modal #ash-quick-save-filter-button")

      # Only the custom rows would be saved, so a filter ticked beside them
      # hides Save, and a save sent by hand is refused.
      for ticked <- ["active", mine.id] do
        {:ok, beside, _html} =
          live(
            conn,
            filtered(@list, [row("code", "equals", "a")]) <> "&selected_filters=#{ticked}"
          )

        assert length(chips(beside)) == 2
        refute has_element?(beside, "#ash-quick-save-filter-button")
        assert render_click(beside, "saved_filter_save", %{"name" => "Both"}) =~ @not_yours
      end

      # Sent by hand, with nothing applied to save.
      render_click(view, "saved_filter_save", %{"name" => "Nothing"})
      assert render(view) =~ @not_yours
      assert [%{name: "Mine"}] = stored()
    end

    test "a name is needed, and held to its length", %{conn: conn} do
      {:ok, view, _html} = live(conn, filtered(@list, [row("code", "starts_with", "SF")]))
      open_save(view)

      assert submit_name(view, "   ") =~ "Enter a name."
      assert submit_name(view, String.duplicate("n", 61)) =~ "Use 60 characters or fewer."
      assert stored() == []

      submit_name(view, String.duplicate("n", 60))
      assert [%{name: name}] = stored()
      assert String.length(name) == 60
    end

    test "always makes a new filter, and the store's refusal of a name the reader " <>
           "already has is told in the list's words",
         %{conn: conn} do
      prefix = unique("SF")
      first = filter_field(code: "#{prefix}-a-first")
      second = filter_field(code: "#{prefix}-b-second")

      {:ok, view, _html} = live(conn, filtered(@list, [row("code", "equals", first.code)]))
      save_as(view, "Mine")
      assert [%{filter: before}] = stored()

      {:ok, view, _html} = live(conn, filtered(@list, [row("code", "equals", second.code)]))
      open_save(view)
      html = submit_name(view, "Mine")

      assert html =~ "A saved filter with that name already exists."
      refute html =~ "has already been taken"
      assert has_element?(view, "#ash-quick-save-filter-name[value='Mine']")
      assert [%{filter: ^before}] = stored()

      submit_name(view, "Mine too")
      assert render(view) =~ "Filter saved as “Mine too”."
      assert Enum.sort(Enum.map(stored(), & &1.name)) == ["Mine", "Mine too"]
    end

    test "deleting a ticked one unticks it, with no complaint about the link",
         %{conn: conn, admin: admin} do
      prefix = unique("SF")
      kept = filter_field(code: "#{prefix}-kept", active: true)
      other = filter_field(code: "#{prefix}-other", active: true)
      mine = saved(admin, "Kept only", [row("code", "equals", kept.code)])

      {:ok, view, _html} = live(conn, @list <> "?selected_filters=active,#{mine.id}")
      assert chips(view) == ["Active only", "Kept only"]

      render_click(view, "saved_filter_open_delete", %{"saved_filter" => mine.id})
      view |> element("#ash-quick-delete-filter-form") |> render_submit()

      html = render(view)
      assert html =~ "Saved filter “Kept only” was deleted."
      refute html =~ @unavailable
      assert chips(view) == ["Active only"]
      assert codes(view, prefix) == Enum.sort([kept.code, other.code])
    end

    test "a rename to a name the reader already has is refused by the store, and told " <>
           "in the list's words",
         %{conn: conn, admin: admin} do
      one = saved(admin, "One", [row("code", "equals", "a")])
      saved(admin, "Two", [row("code", "equals", "b")])

      {:ok, view, _html} = live(conn, @list)

      view
      |> element("[data-saved-filter='#{one.id}'] [data-rename-saved-filter]")
      |> render_click()

      html = view |> element("#ash-quick-rename-filter-form") |> render_submit(%{"name" => "Two"})
      assert html =~ "A saved filter with that name already exists."
      refute html =~ "has already been taken"

      assert menu(view) == ["Active only", "One", "Two"]

      view |> element("#ash-quick-rename-filter-form button[type=button]") |> render_click()
      refute has_element?(view, "#ash-quick-saved-filter-modal")
    end

    test "a name taken in another tab since the list was read is told as taken",
         %{conn: conn, admin: admin} do
      {:ok, view, _html} = live(conn, filtered(@list, [row("code", "starts_with", "SF")]))

      saved(admin, "Taken since", [row("code", "equals", "b")])
      open_save(view)
      html = submit_name(view, "Taken since")

      assert html =~ "A saved filter with that name already exists."
      refute html =~ "has already been taken"
      assert [%{name: "Taken since"}] = stored()
    end

    test "a reader with a hundred saved filters is refused another", %{conn: conn, admin: admin} do
      for i <- 1..100, do: saved(admin, "Filter #{i}", [row("code", "equals", "a")])

      {:ok, view, _html} = live(conn, filtered(@list, [row("code", "starts_with", "SF")]))
      open_save(view)

      assert submit_name(view, "One more") =~
               "You have 100 saved filters here. Delete one to save another."

      assert length(stored()) == 100
    end
  end

  describe "ticked beside other filters" do
    test "two saved filters, a custom one and a predefined one each narrow the list, and " <>
           "removing one restores only its rows",
         %{conn: conn, admin: admin} do
      prefix = unique("SF")
      all = filter_field(code: "#{prefix}-1", active: true, stage: :live, note: "keep")
      _not_active = filter_field(code: "#{prefix}-2", active: false, stage: :live, note: "keep")
      _not_live = filter_field(code: "#{prefix}-3", active: true, stage: :draft, note: "keep")
      _no_note = filter_field(code: "#{prefix}-4", active: true, stage: :live, note: "drop")
      _elsewhere = filter_field(code: "x#{prefix}-5", active: true, stage: :live, note: "keep")

      live_stage = saved(admin, "Live stage", [row("stage", "equals", "live")])
      noted = saved(admin, "Noted", [row("note", "equals", "keep")])
      custom = [row("code", "starts_with", prefix)]

      {:ok, view, _html} =
        live(
          conn,
          filtered(@list, custom) <> "&selected_filters=active,#{live_stage.id},#{noted.id}"
        )

      assert codes(view, prefix) == [all.code]
      custom_chip = "Code starts with #{prefix}"
      assert chips(view) == ["Active only", "Live stage", "Noted", custom_chip]
      assert chip_titles(view) == ["Stage = Live", "Note = keep"]

      untick_chip(view, live_stage.id)
      assert codes(view, prefix) == ["#{prefix}-1", "#{prefix}-3"]
      assert chips(view) == ["Active only", "Noted", custom_chip]

      tick(view, live_stage.id)
      untick_chip(view, noted.id)
      assert codes(view, prefix) == ["#{prefix}-1", "#{prefix}-4"]

      tick(view, noted.id)
      untick_chip(view, "active")
      assert codes(view, prefix) == ["#{prefix}-1", "#{prefix}-2"]
      assert chips(view) == ["Live stage", "Noted", custom_chip]

      # The custom filter held the same one row throughout, and its own ✕
      # removes only it.
      assert custom_rows(view) == custom
      view |> element("[data-filter-chip='code'] [data-remove-filter]") |> render_click()
      assert codes(view, prefix) == ["#{prefix}-1", "#{prefix}-2"]
      assert "x#{prefix}-5" in codes(view)
      assert chips(view) == ["Live stage", "Noted"]
    end

    test "Clear all removes every chip", %{conn: conn, admin: admin} do
      prefix = unique("SF")
      filter_field(code: "#{prefix}-1", active: false, stage: :draft)
      live_stage = saved(admin, "Live stage", [row("stage", "equals", "live")])

      {:ok, view, _html} =
        live(
          conn,
          filtered(@list, [row("code", "starts_with", prefix)]) <>
            "&selected_filters=active,#{live_stage.id}"
        )

      assert codes(view, prefix) == []
      view |> element("#ash-quick-filter-clear") |> render_click()

      assert chips(view) == []
      assert codes(view, prefix) == ["#{prefix}-1"]
      assert_patched(view, @list)
    end

    test "a predefined filter alone has a chip, with no title", %{conn: conn} do
      {:ok, view, _html} = live(conn, @list <> "?selected_filters=active")

      assert chips(view) == ["Active only"]
      assert chip_titles(view) == []
      refute has_element?(view, "#ash-quick-filter-clear")
    end

    test "a saved filter is offered on every list over its resource, and runs on a field " <>
           "that list's form does not offer",
         %{conn: conn, admin: admin} do
      prefix = unique("SF")
      filter_field(code: "#{prefix}-live", stage: :live)
      filter_field(code: "#{prefix}-draft", stage: :draft)
      live_stage = saved(admin, "Live stage", [row("stage", "equals", "live")])

      # This list has no predefined filter, and its form offers only the code.
      {:ok, view, _html} = live(conn, @narrow)
      assert menu(view) == ["Live stage"]

      tick(view, live_stage.id)
      assert codes(view, prefix) == ["#{prefix}-live"]
      assert chips(view) == ["Live stage"]
      refute render(view) =~ "ignored"
    end

    test "a saved filter of another resource is not offered", %{conn: conn, admin: admin} do
      elsewhere = saved(admin, "Elsewhere", [row("code", "equals", "a")], "Example.Test.Secrets")

      {:ok, view, html} = live(conn, @list <> "?selected_filters=#{elsewhere.id}")

      assert html =~ @unavailable
      assert menu(view) == ["Active only"]
      assert chips(view) == []
    end
  end

  describe "another reader's saved filter" do
    setup %{admin: admin, editor: editor} do
      prefix = unique("SF")
      kept = filter_field(code: "#{prefix}-kept")
      other = filter_field(code: "#{prefix}-other")
      theirs = saved(admin, "Admin's own #{prefix}", [row("code", "equals", kept.code)])

      {:ok,
       conn: log_in(build_conn(), editor),
       prefix: prefix,
       theirs: theirs,
       kept: kept,
       other: other}
    end

    test "is not in the menu, and has no rename or delete", %{conn: conn, theirs: theirs} do
      {:ok, view, html} = live(conn, @list)

      assert menu(view) == ["Active only"]
      refute html =~ theirs.name
      refute has_element?(view, "[data-saved-filter]")
      refute has_element?(view, "[data-rename-saved-filter]")
      refute has_element?(view, "[data-delete-saved-filter]")
    end

    test "is refused when its events are sent by hand", %{conn: conn, theirs: theirs} = context do
      {:ok, view, _html} = live(conn, @list)

      for {event, params} <- [
            {"saved_filter_open_rename", %{}},
            {"saved_filter_rename", %{"name" => "Taken over"}},
            {"saved_filter_open_delete", %{}},
            {"saved_filter_delete", %{}}
          ] do
        html = render_click(view, event, Map.put(params, "saved_filter", theirs.id))

        assert html =~ @not_yours, event
        refute html =~ theirs.name, event
        refute has_element?(view, "#ash-quick-saved-filter-modal"), event
      end

      assert [%{name: name}] = stored()
      assert name == theirs.name

      # Ticked by hand, it is a link naming it.
      render_click(view, "toggle-filter", %{"name" => theirs.id})
      assert render(view) =~ @unavailable
      assert chips(view) == []
      assert codes(view, context.prefix) == Enum.sort([context.kept.code, context.other.code])
    end

    test "is dropped from a link that names it, and the list says so",
         %{conn: conn, theirs: theirs} = context do
      {:ok, view, html} = live(conn, @list <> "?selected_filters=#{theirs.id}")

      assert html =~ @unavailable
      refute html =~ theirs.name
      assert chips(view) == []
      assert codes(view, context.prefix) == Enum.sort([context.kept.code, context.other.code])

      # The links the page writes no longer name it.
      [sort] = attribute(view, "th a[href*='sort=code']", "href")
      refute sort =~ theirs.id
    end

    test "a deleted one is dropped the same way", %{admin: admin, theirs: theirs} = context do
      Ash.destroy!(theirs, authorize?: false)

      {:ok, view, html} =
        live(log_in(build_conn(), admin), @list <> "?selected_filters=#{theirs.id}")

      assert html =~ @unavailable
      refute html =~ theirs.name
      assert chips(view) == []
      assert codes(view, context.prefix) == Enum.sort([context.kept.code, context.other.code])
    end

    test "the store refuses the rename and the delete themselves", %{
      editor: editor,
      theirs: theirs
    } do
      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.update(theirs, %{name: "Taken over"}, actor: editor)

      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(theirs, actor: editor)
      assert Ash.read!(SavedFilter, actor: editor) == []
    end
  end

  describe "a saved filter the reader may not run whole" do
    # The viewer may not see the salary. A filter of theirs that names it is
    # refused whole: its code row alone would select other rows than it says.
    test "on a field hidden from the reader, is refused, and the list says so",
         %{viewer: viewer, admin: admin} do
      prefix = unique("SF")
      rich = filter_field(code: "#{prefix}-rich", salary: 91_417)
      poor = filter_field(code: "#{prefix}-poor", salary: 5)
      rows = [row("code", "starts_with", prefix), row("salary", "gt", "1000")]

      own = saved(viewer, "Well paid", rows)

      {:ok, view, html} =
        live(log_in(build_conn(), viewer), @list <> "?selected_filters=#{own.id}")

      assert html =~ "The saved filter “Well paid” can&#39;t be applied here, so it was ignored."
      assert chips(view) == []
      refute ticked?(view, own.id)
      assert codes(view, prefix) == Enum.sort([poor.code, rich.code])
      refute html =~ "91,417"

      # The same rows run whole for a reader who may see the salary.
      as_admin = saved(admin, "Well paid", rows)

      {:ok, view, html} =
        live(log_in(build_conn(), admin), @list <> "?selected_filters=#{as_admin.id}")

      refute html =~ "ignored"
      assert codes(view, prefix) == [rich.code]
      assert chip_titles(view) == ["Code starts with #{prefix} and Salary > 1,000"]
    end

    test "on a `sensitive?` field, is refused", %{conn: conn, admin: admin} do
      secret =
        saved(
          admin,
          "By pin",
          [row("code", "starts_with", "S"), row("pin", "starts_with", "1")],
          "Example.Test.Secrets"
        )

      {:ok, view, html} = live(conn, "/test/secrets?selected_filters=#{secret.id}")

      assert html =~ "The saved filter “By pin” can&#39;t be applied here, so it was ignored."
      assert chips(view) == []
    end

    test "on a field that is gone, or text that is no filter, is refused",
         %{conn: conn, admin: admin} do
      gone =
        saved(admin, "Gone field", [
          row("code", "starts_with", "S"),
          row("no_such_field", "equals", "1")
        ])

      {:ok, broken} =
        Ash.Seed.seed!(SavedFilter, %{
          name: "Broken",
          filter: "not a filter",
          resource: "Example.Test.FilterFields",
          owner_id: admin.id
        })
        |> then(&{:ok, &1})

      for {filter, name} <- [{gone, "Gone field"}, {broken, "Broken"}] do
        {:ok, view, html} = live(conn, @list <> "?selected_filters=#{filter.id}")

        assert html =~ "The saved filter “#{name}” can&#39;t be applied here, so it was ignored."
        assert chips(view) == []
      end
    end
  end

  describe "a saved filter the database cannot run" do
    import ExUnit.CaptureLog

    test "is unticked with every other saved one, and the list reads without them",
         %{conn: conn, admin: admin} do
      product = product(actor: admin)

      # Postgres refuses to cast the value, so the read raises.
      broken = saved(admin, "No such id", [row("id", "equals", "not-a-uuid")], @products)
      fine = saved(admin, "Named", [row("name", "equals", product.name)], @products)

      {{:ok, view, html}, log} =
        with_log(fn ->
          live(conn, "/products?selected_filters=on_sale,#{fine.id},#{broken.id}")
        end)

      assert log =~ "without the saved filters the URL ticked"
      # The log says what raised, without the filter's value.
      assert log =~ "Errors:"
      assert log =~ "Ash.Error"
      refute log =~ "not-a-uuid"
      assert html =~ "The saved filters couldn&#39;t be applied, so they were ignored."
      assert chips(view) == ["On sale"]
      refute ticked?(view, broken.id)
      refute ticked?(view, fine.id)
      assert menu(view) == ["On sale", "Named", "No such id"]
    end

    test "stays ticked when it is the custom filter the database cannot run",
         %{conn: conn, admin: admin} do
      product = product(actor: admin)
      fine = saved(admin, "Named", [row("name", "equals", product.name)], @products)

      {{:ok, view, html}, _log} =
        with_log(fn ->
          live(
            conn,
            "/products?selected_filters=#{fine.id}&custom_filter=" <>
              encode_filter([row("id", "equals", "not-a-uuid")])
          )
        end)

      assert html =~ "That filter couldn&#39;t be applied to this list, so it was ignored."
      refute html =~ "The saved filters couldn&#39;t be applied"
      assert chips(view) == ["Named"]
      assert ticked?(view, fine.id)
      assert product.name in texts(view, "tbody td")
    end

    test "is unticked along with a custom filter the database cannot run either",
         %{conn: conn, admin: admin} do
      broken = saved(admin, "No such id", [row("id", "equals", "not-a-uuid")], @products)

      {{:ok, view, html}, _log} =
        with_log(fn ->
          live(
            conn,
            "/products?selected_filters=#{broken.id}&custom_filter=" <>
              encode_filter([row("id", "equals", "not-a-uuid")])
          )
        end)

      assert chips(view) == []
      refute ticked?(view, broken.id)

      # Both are told, not the custom filter alone.
      assert html =~ "The saved filters couldn&#39;t be applied, so they were ignored."
      assert html =~ "That filter couldn&#39;t be applied to this list, so it was ignored."
    end
  end

  describe "a link" do
    test "naming no filter at all is told so, and keeps its predefined filter", %{conn: conn} do
      {:ok, view, html} = live(conn, @list <> "?selected_filters=active,nothing-by-this-name")

      assert html =~ @unavailable
      assert chips(view) == ["Active only"]
    end

    test "ticks at most ten saved filters", %{conn: conn, admin: admin} do
      ids =
        for i <- 1..11, do: saved(admin, "Filter #{i}", [row("code", "starts_with", "SF")]).id

      {:ok, view, html} = live(conn, @list <> "?selected_filters=#{Enum.join(ids, ",")}")

      assert html =~ @unavailable
      assert length(chips(view)) == 10
    end

    test "ticks a filter saved in another tab since the list was read",
         %{conn: conn, admin: admin} do
      prefix = unique("SF")
      kept = filter_field(code: "#{prefix}-kept")
      filter_field(code: "#{prefix}-other")

      {:ok, view, _html} = live(conn, @list)
      since = saved(admin, "Since", [row("code", "equals", kept.code)])

      html = render_patch(view, @list <> "?selected_filters=#{since.id}")

      refute html =~ @unavailable
      assert chips(view) == ["Since"]
      assert codes(view, prefix) == [kept.code]
      assert menu(view) == ["Active only", "Since"]
    end
  end

  defp filtered(path, rows), do: path <> "?custom_filter=" <> encode_filter(rows)

  defp save_as(view, name) do
    open_save(view)
    submit_name(view, name)
  end

  defp open_save(view),
    do: view |> element("#ash-quick-filter-chips #ash-quick-save-filter-button") |> render_click()

  defp submit_name(view, name),
    do: view |> element("#ash-quick-save-filter-form") |> render_submit(%{"name" => name})

  defp tick(view, id),
    do: view |> element("[data-saved-filter='#{id}'] > span") |> render_click()

  defp untick_chip(view, name),
    do: view |> element("[data-named-filter='#{name}'] [data-remove-filter]") |> render_click()

  defp ticked?(view, id), do: has_element?(view, "input#filter_#{id}[checked]")

  defp menu(view), do: texts(view, "#filters-menu li")
  defp saved_ids(view), do: attribute(view, "[data-saved-filter]", "data-saved-filter")

  defp chips(view), do: texts(view, "[data-filter-chip] > span[id$='-text']")
  defp chip_titles(view), do: attribute(view, "[data-filter-chip]", "title")

  defp codes(view), do: texts(view, "td")

  defp codes(view, prefix),
    do: view |> codes() |> Enum.filter(&String.starts_with?(&1, prefix)) |> Enum.sort()

  # The custom filter's rows, as the page's own links carry them.
  defp custom_rows(view) do
    [href | _] = attribute(view, "th a[href*='custom_filter=']", "href")
    %{"custom_filter" => text} = href |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    %{"children" => rows} = text |> Base.decode64!() |> JSON.decode!()
    Enum.map(rows, &Map.take(&1, ~w(field_name operator value)))
  end

  defp stored, do: Ash.read!(SavedFilter, authorize?: false)

  defp saved(owner, name, rows, resource \\ "Example.Test.FilterFields") do
    Ash.Seed.seed!(SavedFilter, %{
      name: name,
      filter: rows |> encode_filter() |> URI.decode_www_form(),
      resource: resource,
      owner_id: owner.id
    })
  end

  defp row(field, operator, value),
    do: %{"field_name" => field, "operator" => operator, "value" => value}

  defp encode_filter(rows) do
    %{"operator" => "and", "children" => rows}
    |> JSON.encode!()
    |> :base64.encode()
    |> URI.encode_www_form()
  end

  defp filter_field(attrs), do: Ash.create!(FilterFields, Map.new(attrs), authorize?: false)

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
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end
end
