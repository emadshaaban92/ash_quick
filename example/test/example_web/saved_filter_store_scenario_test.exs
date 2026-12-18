defmodule ExampleWeb.SavedFilterStoreScenarioTest do
  @moduledoc """
  What `config :ash_quick, saved_filter_resource:` changes on a list: with
  no store, nothing; with a store that keeps one set of filters for each
  page, a filter is offered only where it was saved.

  Not async: the store is application config, which every list reads.
  """
  use ExampleWeb.FeatureCase, async: false

  alias Example.Accounts.SavedFilter
  alias Example.Test.ClosedSavedFilter
  alias Example.Test.FilterFields
  alias Example.Test.PagedSavedFilter
  alias Example.Test.SharedSavedFilter

  @list "/test/saved_filters"
  @narrow "/test/saved_filters_narrow"

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  defp configure_store(store) do
    configured = Application.get_env(:ash_quick, :saved_filter_resource)
    Application.put_env(:ash_quick, :saved_filter_resource, store)
    on_exit(fn -> Application.put_env(:ash_quick, :saved_filter_resource, configured) end)
  end

  describe "with no store" do
    test "a list offers no saved filter, no way to save one, and reads no entry it does " <>
           "not know",
         %{conn: conn, admin: admin} do
      prefix = unique("SF")
      kept = filter_field(code: "#{prefix}-kept")
      other = filter_field(code: "#{prefix}-other")

      kept_only =
        Ash.Seed.seed!(SavedFilter, %{
          name: "Kept only",
          filter: text([row("code", "equals", kept.code)]),
          resource: "Example.Test.FilterFields",
          owner_id: admin.id
        })

      configure_store(nil)

      {:ok, view, html} =
        live(
          conn,
          @list <>
            "?show_custom_filter=true&selected_filters=#{kept_only.id}&custom_filter=" <>
            URI.encode_www_form(text([row("code", "starts_with", prefix)]))
        )

      assert has_element?(view, "#ash-quick-filter-modal")
      refute has_element?(view, "#ash-quick-save-filter")
      assert texts(view, "#filters-menu li") == ["Active only"]
      refute html =~ "Kept only"
      refute html =~ "ignored"

      # The entry filters nothing, and has no chip.
      assert texts(view, "[data-filter-chip] > span[id$='-text']") == [
               "Code starts with #{prefix}"
             ]

      cells = texts(view, "td")
      assert kept.code in cells and other.code in cells

      # Sent by hand, the events do nothing.
      render_click(view, "saved_filter_save", %{"name" => "By hand"})
      render_click(view, "saved_filter_delete", %{"saved_filter" => kept_only.id})
      assert [%{name: "Kept only"}] = Ash.read!(SavedFilter, authorize?: false)
    end

    test "a list with no predefined filter has no Filter menu", %{conn: conn} do
      configure_store(nil)
      {:ok, view, _html} = live(conn, @narrow)
      refute has_element?(view, "#filters-menu")
    end
  end

  describe "with a store that keeps one set of filters for each page" do
    setup do
      configure_store(PagedSavedFilter)
      on_exit(fn -> Ash.bulk_destroy!(PagedSavedFilter, :destroy, %{}, authorize?: false) end)
    end

    test "a filter is offered on the page it was saved on, and on no other",
         %{conn: conn} do
      prefix = unique("SF")
      filter_field(code: "#{prefix}-kept")

      {:ok, view, _html} =
        live(
          conn,
          @list <>
            "?show_custom_filter=true&custom_filter=" <>
            URI.encode_www_form(text([row("code", "starts_with", prefix)]))
        )

      view |> element("#ash-quick-save-filter-button") |> render_click()
      view |> element("#ash-quick-save-filter-form") |> render_submit(%{"name" => "Here only"})

      assert texts(view, "#filters-menu li") == ["Active only", "Here only"]

      [id] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-saved-filter]")
        |> LazyHTML.attribute("data-saved-filter")

      {:ok, narrow, html} = live(conn, @narrow <> "?selected_filters=#{id}")

      refute has_element?(narrow, "#filters-menu")
      refute html =~ "Here only"
      assert html =~ "A filter in that link isn&#39;t available, so it was ignored."
    end
  end

  describe "with a store whose filters every reader sees, only the owner renames, and " <>
             "nobody deletes" do
    setup %{admin: admin} do
      configure_store(SharedSavedFilter)
      on_exit(fn -> Ash.bulk_destroy!(SharedSavedFilter, :destroy, %{}, authorize?: false) end)

      prefix = unique("SF")
      kept = filter_field(code: "#{prefix}-kept")
      filter_field(code: "#{prefix}-other")

      shared =
        Ash.Seed.seed!(SharedSavedFilter, %{
          name: "Shared",
          filter: text([row("code", "equals", kept.code)]),
          resource: "Example.Test.FilterFields",
          owner_id: admin.id
        })

      {:ok, shared: shared, kept: kept, prefix: prefix}
    end

    test "the owner has Rename and no Delete, and a delete sent by hand is refused",
         %{conn: conn, shared: shared} do
      {:ok, view, _html} = live(conn, @list)

      assert has_element?(view, "[data-rename-saved-filter]")
      refute has_element?(view, "[data-delete-saved-filter]")

      for event <- ["saved_filter_open_delete", "saved_filter_delete"] do
        html = render_click(view, event, %{"saved_filter" => shared.id})

        assert html =~ "That saved filter isn&#39;t available.", event
        refute has_element?(view, "#ash-quick-saved-filter-modal"), event
      end

      assert [%{name: "Shared"}] = Ash.read!(SharedSavedFilter, authorize?: false)
    end

    test "another reader saves under the same name, and makes a filter of their own",
         %{editor: editor, shared: shared, kept: kept, prefix: prefix} do
      before = shared.filter

      {:ok, view, _html} =
        live(
          log_in(build_conn(), editor),
          @list <>
            "?custom_filter=" <> URI.encode_www_form(text([row("code", "starts_with", prefix)]))
        )

      view |> element("#ash-quick-save-filter-button") |> render_click()
      view |> element("#ash-quick-save-filter-form") |> render_submit(%{"name" => "Shared"})

      assert render(view) =~ "Filter saved as “Shared”."

      assert [%{owner_id: one, filter: one_filter}, %{owner_id: two, filter: two_filter}] =
               SharedSavedFilter |> Ash.read!(authorize?: false) |> Enum.sort_by(& &1.id)

      assert {one, one_filter} == {shared.owner_id, before}
      assert two == editor.id and two_filter != before
      assert kept.code in texts(view, "td")
    end

    test "another reader ticks it, has neither Rename nor Delete, and a rename sent by " <>
           "hand is refused",
         %{editor: editor, shared: shared, kept: kept, prefix: prefix} do
      {:ok, view, _html} =
        live(log_in(build_conn(), editor), @list <> "?selected_filters=#{shared.id}")

      assert texts(view, "[data-filter-chip] > span[id$='-text']") == ["Shared"]
      assert Enum.filter(texts(view, "td"), &String.starts_with?(&1, prefix)) == [kept.code]

      refute has_element?(view, "[data-rename-saved-filter]")
      refute has_element?(view, "[data-delete-saved-filter]")

      for {event, params} <- [
            {"saved_filter_open_rename", %{}},
            {"saved_filter_rename", %{"name" => "Taken over"}}
          ] do
        html = render_click(view, event, Map.put(params, "saved_filter", shared.id))

        assert html =~ "That saved filter isn&#39;t available.", event
        refute has_element?(view, "#ash-quick-saved-filter-modal"), event
      end

      assert [%{name: "Shared"}] = Ash.read!(SharedSavedFilter, authorize?: false)
    end
  end

  describe "with a store shared by more readers than a menu holds" do
    setup do
      configure_store(SharedSavedFilter)
      on_exit(fn -> Ash.bulk_destroy!(SharedSavedFilter, :destroy, %{}, authorize?: false) end)
    end

    test "a link ticks a filter the menu left out", %{conn: conn, admin: admin} do
      prefix = unique("SF")
      kept = filter_field(code: "#{prefix}-kept")
      filter_field(code: "#{prefix}-other")

      for i <- 1..100, do: shared(admin, "Filter #{i}", [row("code", "equals", "a")])
      last = shared(admin, "Past the menu", [row("code", "equals", kept.code)])

      {:ok, view, html} = live(conn, @list <> "?selected_filters=#{last.id}")

      refute html =~ "ignored"
      assert texts(view, "[data-filter-chip] > span[id$='-text']") == ["Past the menu"]
      assert Enum.filter(texts(view, "td"), &String.starts_with?(&1, prefix)) == [kept.code]
    end

    test "a reader's own filter stays in the menu past a hundred of other people's",
         %{conn: conn, admin: admin, editor: editor} do
      for i <- 1..100, do: shared(editor, "Filter #{i}", [row("code", "equals", "a")])
      zed = shared(admin, "Zed", [row("code", "equals", "b")])

      {:ok, view, _html} = live(conn, @list)

      assert length(texts(view, "[data-saved-filter]")) == 100
      assert has_element?(view, ~s([data-saved-filter="#{zed.id}"] [data-rename-saved-filter]))
    end

    test "the menu lists a reader's own filters first, each part by name",
         %{conn: conn, admin: admin, editor: editor} do
      alpha = shared(admin, "Alpha", [row("code", "equals", "a")])
      zed = shared(admin, "Zed", [row("code", "equals", "a")])
      beta = shared(editor, "Beta", [row("code", "equals", "a")])

      {:ok, view, _html} = live(conn, @list)

      ids =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-saved-filter]")
        |> LazyHTML.attribute("data-saved-filter")

      assert ids == [alpha.id, zed.id, beta.id]
    end

    # Nobody deletes from this store, so nobody is at the cap.
    test "a hundred filters a reader may not delete do not stop a save",
         %{conn: conn, admin: admin} do
      for i <- 1..100, do: shared(admin, "Filter #{i}", [row("code", "equals", "a")])

      {:ok, view, _html} =
        live(
          conn,
          @list <> "?custom_filter=" <> URI.encode_www_form(text([row("code", "equals", "a")]))
        )

      view |> element("#ash-quick-save-filter-button") |> render_click()
      view |> element("#ash-quick-save-filter-form") |> render_submit(%{"name" => "One more"})

      assert render(view) =~ "Filter saved as “One more”."
      assert length(Ash.read!(SharedSavedFilter, authorize?: false)) == 101
    end
  end

  describe "with a store that cannot be read" do
    setup do
      configure_store(ClosedSavedFilter)
    end

    test "a store that fails shows no saved filter, and the failure is logged",
         %{conn: conn} do
      Application.put_env(:example, :saved_filter_store_down, true)
      on_exit(fn -> Application.delete_env(:example, :saved_filter_store_down) end)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          {:ok, view, _html} = live(conn, @list)
          assert texts(view, "#filters-menu li") == ["Active only"]
        end)

      assert log =~
               "AshQuick could not read the saved filters in Example.Test.ClosedSavedFilter"

      assert log =~ "the store is down"
    end

    test "a reader its policies refuse has no saved filter, and nothing is logged",
         %{editor: editor} do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          {:ok, view, _html} = live(log_in(build_conn(), editor), @list)
          assert texts(view, "#filters-menu li") == ["Active only"]
        end)

      refute log =~ "saved filters"
    end
  end

  # The generated store's commented example, against Postgres.
  test "the generated store's rows can be read by the page they were saved on",
       %{admin: admin} do
    require Ash.Query

    for page <- ["A", "B"] do
      Ash.Seed.seed!(SavedFilter, %{
        name: "On #{page}",
        filter: text([row("code", "equals", "a")]),
        resource: "Example.Test.FilterFields",
        context: %{"quick_view" => page},
        owner_id: admin.id
      })
    end

    assert [%{name: "On B"}] =
             SavedFilter
             |> Ash.Query.filter(context[:quick_view] == "B")
             |> Ash.read!(actor: admin)
  end

  defp row(field, operator, value),
    do: %{"field_name" => field, "operator" => operator, "value" => value}

  defp text(rows),
    do: %{"operator" => "and", "children" => rows} |> JSON.encode!() |> :base64.encode()

  defp shared(owner, name, rows) do
    Ash.Seed.seed!(SharedSavedFilter, %{
      name: name,
      filter: text(rows),
      resource: "Example.Test.FilterFields",
      owner_id: owner.id
    })
  end

  defp filter_field(attrs), do: Ash.create!(FilterFields, Map.new(attrs), authorize?: false)

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end
end
