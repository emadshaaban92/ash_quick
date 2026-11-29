defmodule ExampleWeb.ListScenarioTest do
  @moduledoc """
  Working a list page: search it, page through it, filter it, export it.

  Everything here is a round trip through the URL. A QuickView reads its own
  state back out of the query string on every `handle_params`, and corrects the
  URL to say what the page actually did — so "the page is showing what I asked
  for" and "the URL says what the page is showing" are the same assertion, and
  a link copied out of the address bar reproduces the page.

  `AshQuick.LiveView.URLParamsTest` covers the decoder itself, including
  everything a hostile query string can be. What it cannot cover is whether the
  page acts on what was decoded, which is what is driven here.

  Sorting by a column header is driven in `ExampleWeb.SortScenarioTest`. The
  ordering `sort_by` produces is asserted here all the same, because it is what
  decides which rows a page of results contains.
  """
  use ExampleWeb.FeatureCase, async: true

  import ExUnit.CaptureLog

  alias Example.Test.S3Stub

  # `render_async/1` defaults to 100 ms, which is not a budget an export can be
  # held to: the suite runs `async: true`, so the task generating the file is
  # competing for schedulers with every other case. Under load it loses that
  # race often enough to fail one run in three, and passes every time in
  # isolation — the shape a timeout that is simply too short shows up in.
  @export_timeout to_timeout(second: 5)

  setup %{admin: admin} do
    brand = brand(name: "Northwind Outfitters", actor: admin)
    category = category(name: "Tents", actor: admin)

    %{brand: brand, category: category}
  end

  describe "search" do
    test "narrows the page to what matched, and says so in the URL", ctx do
      %{conn: conn, admin: admin, brand: brand, category: category} = ctx

      tent = product(name: "Four-season tent", brand: brand, category: category, actor: admin)
      lamp = product(name: "Headlamp", brand: brand, category: category, actor: admin)

      conn
      |> log_in(admin)
      |> visit(~p"/products")
      |> assert_has("td", text: tent.name)
      |> assert_has("td", text: lamp.name)
      |> fill_in("Search", with: "tent")
      |> assert_has("td", text: tent.name)
      |> refute_has("td", text: lamp.name)
      # The typing put it there: a reader can copy the address bar and get the
      # same page back.
      |> assert_path(~p"/products", query_params: %{"search" => "tent"})

      # And arriving at that URL cold is the same page, which is the half a
      # round trip needs to be worth anything.
      conn
      |> log_in(admin)
      |> visit(~p"/products?search=tent")
      |> assert_has("td", text: tent.name)
      |> refute_has("td", text: lamp.name)
    end

    test "searches every field the resource's lookup action names", ctx do
      %{conn: conn, admin: admin} = ctx

      product = product(name: "Four-season tent", actor: admin)

      # `Example.Catalog.Preparations.ProductsSearch` matches name *or* sku, and
      # the page passes the term to it without knowing either.
      conn
      |> log_in(admin)
      |> visit(~p"/products?search=#{product.sku}")
      |> assert_has("td", text: product.name)
    end
  end

  describe "pagination" do
    setup %{admin: admin, brand: brand, category: category} do
      # Named so they sort predictably under the action's `name: :asc`.
      products =
        for n <- 1..5 do
          product(
            name: "Tent #{n}",
            brand: brand,
            category: category,
            actor: admin
          )
        end

      %{products: products}
    end

    test "shows a page at a time, and counts the whole result", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products?limit=2")
      |> assert_has("*", text: "Showing 1-2 of 5")
      |> assert_has("td", text: "Tent 1")
      |> assert_has("td", text: "Tent 2")
      |> refute_has("td", text: "Tent 3")
    end

    test "walks to the next page and back, keeping the page size", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products?limit=2")
      |> click_link("2")
      |> assert_has("*", text: "Showing 3-4 of 5")
      |> assert_has("td", text: "Tent 3")
      |> refute_has("td", text: "Tent 1")
      # The size the reader asked for rides along, so paging does not silently
      # reset it.
      |> assert_path(~p"/products", query_params: %{"limit" => "2", "page" => "2"})
      |> click_link("[aria-label='Previous page']", "")
      |> assert_has("*", text: "Showing 1-2 of 5")
      |> assert_has("td", text: "Tent 1")
    end

    # `min(offset + 1, count)` clamps the footer's arithmetic and nothing clamps
    # the query, so this page once read "Showing 5-5 of 5" over no rows at all.
    # Only reachable by typing a URL — the pager never offers a page past the
    # last, which the test below is the other half of.
    test "a page past the end says it is empty rather than claiming a row", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products?limit=2&page=99")
      |> assert_has("*", text: "No results on this page, of 5 in total")
      |> refute_has("*", text: "Showing 5-5 of 5")
      |> refute_has("td", text: "Tent 5")
    end

    # The pager builds every one of its links off the current page, so it has to
    # be clamped too — otherwise two of the four lead to another page past the
    # end, and `98` is drawn as though it were one.
    test "and its pager offers only pages that exist", ctx do
      %{conn: conn, admin: admin} = ctx

      session =
        conn
        |> log_in(admin)
        |> visit(~p"/products?limit=2&page=99")
        |> refute_has(".join a", text: "98")

      # The last page is where a visitor sent past the end actually is.
      session
      |> assert_has(".join a[aria-current='page']", text: "3")
      |> click_link(".join a", "1")
      |> assert_has("td", text: "Tent 1")
    end

    # The boundary of that condition: no rows and no count is not a page past the
    # end, it is an empty result set, and the arithmetic was never wrong there.
    test "a result set with nothing in it is not treated as a page past the end", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products?search=nothing-matches-this")
      |> assert_has("*", text: "Showing 0-0 of 0")
    end

    test "every page the pager itself offers has the rows its footer claims", ctx do
      %{conn: conn, admin: admin} = ctx

      # The three real pages, which is what a reader can reach by clicking.
      for {page, footer, name} <- [
            {1, "Showing 1-2 of 5", "Tent 1"},
            {2, "Showing 3-4 of 5", "Tent 3"},
            {3, "Showing 5-5 of 5", "Tent 5"}
          ] do
        conn
        |> log_in(admin)
        |> visit(~p"/products?limit=2&page=#{page}")
        |> assert_has("*", text: footer)
        |> assert_has("td", text: name)
      end
    end

    test "the whole result fits on one page when nothing asked otherwise", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products")
      |> assert_has("*", text: "Showing 1-5 of 5")
      # No pager at all: it is drawn only when there is more than one page.
      |> refute_has("[aria-label='Previous page']")
      # Nor a page size select, since every size shows the same five rows.
      |> refute_has("#page-size")
    end
  end

  describe "page size" do
    setup %{admin: admin, brand: brand, category: category} do
      for n <- 1..30 do
        product(
          name: "Tent #{String.pad_leading("#{n}", 2, "0")}",
          brand: brand,
          category: category,
          actor: admin
        )
      end

      :ok
    end

    test "opens at the action's default and offers larger pages", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products")
      |> assert_has("*", text: "Showing 1-20 of 30")
      |> assert_has("#page-size option[selected]", text: "20")
      |> assert_has("#page-size option", text: "250")
      |> select("Rows per page", option: "50")
      |> assert_path(~p"/products", query_params: %{"limit" => "50"})
      |> assert_has("*", text: "Showing 1-30 of 30")
      |> assert_has("td", text: "Tent 30")
    end

    # Every row fits at 50, but the default is smaller, so the select stays to
    # go back to it.
    test "stays on a list read past its default, to go back to it", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products?limit=50")
      |> assert_has("*", text: "Showing 1-30 of 30")
      |> select("Rows per page", option: "20")
      |> assert_path(~p"/products", query_params: %{})
      |> assert_has("*", text: "Showing 1-20 of 30")
    end

    test "starts again from the first page, and the default drops from the URL", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> log_in(admin)
      |> visit(~p"/products?limit=10&page=3")
      |> assert_has("*", text: "Showing 21-30 of 30")
      |> select("Rows per page", option: "50")
      |> assert_path(~p"/products", query_params: %{"limit" => "50"})
      |> assert_has("*", text: "Showing 1-30 of 30")
      |> select("Rows per page", option: "20")
      |> assert_path(~p"/products", query_params: %{})
      |> assert_has("*", text: "Showing 1-20 of 30")
    end
  end

  describe "a saved filter" do
    test "toggles the rows it names, and survives a reload", ctx do
      %{conn: conn, admin: admin, brand: brand, category: category} = ctx

      on_sale =
        product(
          name: "Clearance tent",
          tags: [:sale],
          brand: brand,
          category: category,
          actor: admin
        )

      full_price =
        product(name: "Full price tent", brand: brand, category: category, actor: admin)

      # `filters:` on `ExampleWeb.ProductLive.Quick` — a raw `Ash.Expr`, applied
      # by name.
      session =
        conn
        |> log_in(admin)
        |> visit(~p"/products")
        |> assert_has("td", text: full_price.name)
        |> toggle_filter("On sale")

      session
      |> assert_has("td", text: on_sale.name)
      |> refute_has("td", text: full_price.name)
      |> assert_path(~p"/products", query_params: %{"selected_filters" => "on_sale"})

      # Arriving at the URL the toggle produced is the same page.
      conn
      |> log_in(admin)
      |> visit(~p"/products?selected_filters=on_sale")
      |> assert_has("td", text: on_sale.name)
      |> refute_has("td", text: full_price.name)

      # And toggling it off puts everything back, so the assertion above is
      # about the filter rather than about the other row never rendering.
      session
      |> toggle_filter("On sale")
      |> assert_has("td", text: full_price.name)
    end

    test "a filter the page does not offer is ignored rather than raised", ctx do
      %{conn: conn, admin: admin} = ctx

      product = product(name: "Four-season tent", actor: admin)

      # Nothing in a query string is trusted, and a name no filter answers to
      # narrows nothing.
      conn
      |> log_in(admin)
      |> visit(~p"/products?selected_filters=no_such_filter")
      |> assert_has("td", text: product.name)
    end
  end

  describe "export" do
    # Like every modal, it closes only by its ✕: no backdrop to click away.
    test "opens a modal that closes only by its ✕", %{conn: conn, admin: admin} do
      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      view |> element("a", "CSV") |> render_click()
      render_async(view, @export_timeout)

      assert has_element?(view, "#ash-quick-export-modal")
      refute has_element?(view, "#ash-quick-export-modal .modal-backdrop")

      assert has_element?(
               view,
               "#ash-quick-export-modal[aria-labelledby='ash-quick-export-modal-title']"
             )

      assert has_element?(view, "#ash-quick-export-modal-title", "Export")

      view |> element("#ash-quick-export-modal a[aria-label=Close]") |> render_click()
      refute has_element?(view, "#ash-quick-export-modal")
    end

    test "writes the rows the page is showing, with the columns it is showing", ctx do
      %{conn: conn, admin: admin, brand: brand, category: category} = ctx

      tent = product(name: "Four-season tent", brand: brand, category: category, actor: admin)
      lamp = product(name: "Headlamp", brand: brand, category: category, actor: admin)

      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      view |> element("a", "CSV") |> render_click()
      render_async(view, @export_timeout)

      csv = exported_csv(admin)

      # `export_fields` falls back to the list's own fields, so the header is
      # what the table's columns are called — including the relationship paths,
      # rendered by name rather than by id.
      [header | rows] = String.split(csv, "\r\n", trim: true)
      assert header =~ "Sku"
      assert header =~ "Brand"
      refute header =~ "Description"

      assert Enum.any?(rows, &(&1 =~ tent.name and &1 =~ brand.name and &1 =~ category.name))
      assert Enum.any?(rows, &(&1 =~ lamp.name))
      refute csv =~ tent.brand_id
    end

    test "exports what a search narrowed it to, not the whole table", ctx do
      %{conn: conn, admin: admin} = ctx

      tent = product(name: "Four-season tent", actor: admin)
      lamp = product(name: "Headlamp", actor: admin)

      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products?search=tent")

      view |> element("a", "CSV") |> render_click()
      render_async(view, @export_timeout)

      csv = exported_csv(admin)

      assert csv =~ tent.name
      refute csv =~ lamp.name
    end

    # Opened from a CSV, a cell that starts like a formula is run as one.
    test "writes a name that starts like a formula as text", ctx do
      %{conn: conn, admin: admin} = ctx

      product(name: "=HYPERLINK(\"http://example.test\")", actor: admin)

      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      view |> element("a", "CSV") |> render_click()
      render_async(view, @export_timeout)

      csv = exported_csv(admin)
      assert csv =~ "'=HYPERLINK("
      refute csv =~ ~r/(^|,)"?=HYPERLINK/m
    end

    # A ticked id reaches the page as an event, which anybody can write. The
    # rows a selection exports are the ticked rows the page is showing.
    test "a ticked id the page is not showing exports nothing of it", ctx do
      %{conn: conn, admin: admin} = ctx

      tent = product(name: "Four-season tent", actor: admin)
      lamp = product(name: "Headlamp", actor: admin)

      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products?search=tent")
      render_change(view, "table-form-change", %{tent.id => "on", lamp.id => "on"})

      view |> element("a", "CSV") |> render_click()
      render_async(view, @export_timeout)

      csv = exported_csv(admin)
      assert csv =~ tent.name
      refute csv =~ lamp.name
    end

    # Issue #141: Retry pushed an event nothing handled, and the page crashed.
    test "a failed export's Retry runs it again", ctx do
      %{conn: conn, admin: admin} = ctx

      tent = product(name: "Four-season tent", actor: admin)

      key = refuse_exports(admin)
      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      # The task generating the file dies of the refusal. Its crash is logged,
      # and Tower's log handler reports it with the reason.
      capture_log(fn ->
        view |> element("a", "CSV") |> render_click()
        render_async(view, @export_timeout)
      end)

      assert has_element?(view, "#ash-quick-export-modal", "Failed to export")
      refute has_element?(view, "#ash-quick-export-modal a", "Download")
      assert eventually(fn -> reported?(key) end), "the failed export was not reported"

      retry_export(view, key)

      assert has_element?(view, "#ash-quick-export-modal a", "Download")
      refute has_element?(view, "#ash-quick-export-modal", "Failed to export")
      assert exported_csv(admin) =~ tent.name
    end

    test "Retry exports the rows that were selected", ctx do
      %{conn: conn, admin: admin} = ctx

      tent = product(name: "Four-season tent", actor: admin)
      lamp = product(name: "Headlamp", actor: admin)

      key = refuse_exports(admin)
      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")
      render_change(view, "table-form-change", %{tent.id => "on"})

      fail_export(view, "CSV")
      retry_export(view, key)

      csv = exported_csv(admin)
      assert csv =~ tent.name
      refute csv =~ lamp.name
    end

    test "Retry exports in the format that failed", ctx do
      %{conn: conn, admin: admin} = ctx

      product(name: "Four-season tent", actor: admin)

      key = refuse_exports(admin)
      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      fail_export(view, "Excel")
      retry_export(view, key)

      assert has_element?(view, "#ash-quick-export-modal a", "Download")
      assert [_workbook] = Enum.filter(S3Stub.keys(), &(&1 =~ key and &1 =~ ".xlsx"))
    end

    # Each export streams a whole list, so a page runs one at a time. A held
    # upload keeps the first one running; a second would be held too.
    test "an export asked for while one runs is ignored", ctx do
      %{conn: conn, admin: admin} = ctx

      product(name: "Four-season tent", actor: admin)

      key = "exports/#{admin.id}/products-"
      S3Stub.refuse(key, hold: true)
      on_exit(fn -> S3Stub.accept(key) end)

      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      capture_log(fn ->
        view |> element("a", "CSV") |> render_click()
        assert_receive {S3Stub, :held, upload}, @export_timeout

        view |> element("a", "Excel") |> render_click()
        refute_receive {S3Stub, :held, _second}, 300

        S3Stub.release(upload)
        render_async(view, @export_timeout)
      end)

      assert has_element?(view, "#ash-quick-export-modal", "Failed to export")
    end

    # The running export is what refuses a second, so a patch keeps it.
    test "an export asked for after a patch, while one runs, is ignored", ctx do
      %{conn: conn, admin: admin} = ctx

      product(name: "Four-season tent", actor: admin)

      key = "exports/#{admin.id}/products-"
      S3Stub.refuse(key, hold: true)
      on_exit(fn -> S3Stub.accept(key) end)

      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      capture_log(fn ->
        view |> element("a", "CSV") |> render_click()
        assert_receive {S3Stub, :held, upload}, @export_timeout

        render_patch(view, ~p"/products?search=tent")
        assert has_element?(view, "#ash-quick-export-modal")

        view |> element("a", "CSV") |> render_click()
        refute_receive {S3Stub, :held, _second}, 300

        S3Stub.release(upload)
        render_async(view, @export_timeout)
      end)

      assert has_element?(view, "#ash-quick-export-modal", "Failed to export")
    end

    # A patch resets the list's assigns while the export's task runs on, and
    # LiveView draws the modal again when the task ends.
    test "Retry still works after a patch landed during the export", ctx do
      %{conn: conn, admin: admin} = ctx

      tent = product(name: "Four-season tent", actor: admin)

      key = "exports/#{admin.id}/products-"
      S3Stub.refuse(key, hold: true)
      on_exit(fn -> S3Stub.accept(key) end)

      {:ok, view, _html} = live(log_in(conn, admin), ~p"/products")

      capture_log(fn ->
        view |> element("a", "CSV") |> render_click()
        assert_receive {S3Stub, :held, upload}, @export_timeout

        render_patch(view, ~p"/products?search=tent")
        S3Stub.release(upload)
        render_async(view, @export_timeout)
      end)

      assert has_element?(view, "#ash-quick-export-modal", "Failed to export")

      retry_export(view, key)

      assert has_element?(view, "#ash-quick-export-modal a", "Download")
      assert exported_csv(admin) =~ tent.name
    end

    test "offers the formats the host's dependencies actually support", ctx do
      %{conn: conn, admin: admin} = ctx

      product(name: "Four-season tent", actor: admin)

      # `exceed`, `nimble_csv` and `briefly` are dependencies of the example
      # app, so both formats are offered. No product action carries
      # `AshQuick.Print`, so nothing here prints.
      assert AshQuick.Config.export_formats() == [:xlsx, :csv]

      conn
      |> log_in(admin)
      |> visit(~p"/products")
      |> assert_has("a", text: "CSV")
      |> assert_has("a", text: "Excel")
      |> refute_has("*", text: "Print")
    end
  end

  # Exports are keyed by the actor, and every test makes its own users — so this
  # finds exactly the file this test's click produced.
  defp exported_csv(actor) do
    key = "exports/#{actor.id}/products-"

    assert body =
             Enum.find_value(
               1..40,
               fn _attempt ->
                 case find_export(key) do
                   nil ->
                     Process.sleep(25)
                     nil

                   body ->
                     body
                 end
               end
             ),
           "nothing was uploaded under #{key}"

    body
  end

  # Makes this actor's exports fail until the test ends, and gives back the
  # prefix their keys start with.
  defp refuse_exports(actor) do
    key = "exports/#{actor.id}/products-"
    S3Stub.refuse(key)
    on_exit(fn -> S3Stub.accept(key) end)
    key
  end

  defp fail_export(view, format) do
    capture_log(fn ->
      view |> element("a", format) |> render_click()
      render_async(view, @export_timeout)
    end)

    assert has_element?(view, "#ash-quick-export-modal", "Failed to export")
  end

  defp retry_export(view, key) do
    S3Stub.accept(key)
    view |> element("#ash-quick-export-modal button", "Retry") |> render_click()
    render_async(view, @export_timeout)
  end

  # The report arrives through the logger, after the task has died.
  defp eventually(check) do
    Enum.any?(1..40, fn _attempt -> check.() or wait_a_moment() end)
  end

  defp wait_a_moment do
    Process.sleep(25)
    false
  end

  # Tower's default reporter keeps what was reported in memory.
  defp reported?(key) do
    Enum.any?(Tower.EphemeralReporter.events(), &(inspect(&1.reason) =~ key))
  end

  defp find_export(prefix) do
    S3Stub.keys()
    |> Enum.find(&String.contains?(&1, prefix))
    |> case do
      nil -> nil
      key -> S3Stub.body(key)
    end
  end
end
