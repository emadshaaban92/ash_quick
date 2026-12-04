defmodule ExampleWeb.Browser.MenusTest do
  @moduledoc """
  A list's menus in a real browser: a row's actions, a cell's filters, Export
  and the Filter panel. One hook on the list's section opens and closes them
  all (`AshQuick.LiveView.Components.Menu`), and its keys are a menu
  button's: Enter, Space or ↓ open onto the first entry, ↑ onto the last,
  ↓ ↑ Home End move, Escape closes back onto the button, and Tab, a click
  outside or another menu close it. `ExampleWeb.AccessibilityScenarioTest`
  reads the markup; these press the keys.

  In both directions: a menu lines its end up with its button's and grows
  toward the line's start, which in Arabic is the right, and must stay inside
  the part of the page that shows it either way: the window, and the list's
  card, which cuts off what runs past it. On a phone the list's Export,
  Actions and Filter sit at the line's start, so the first of them grows
  toward its end instead, and a box with too little room beside its button
  slides back into view.
  """
  use ExampleWeb.BrowserCase,
    parameterize: [%{locale: :en}, %{locale: :ar}]

  setup %{locale: locale} do
    %{admin: admin} = roles()
    admin = Ash.update!(admin, %{locale: locale}, authorize?: false)
    product = product(name: unique("Menu tent "), actor: admin)
    %{admin: admin, product: product, row: "#{product.id}-row-actions-dropdown"}
  end

  defp open_list(conn, admin) do
    conn
    |> log_in(admin)
    |> visit("/products")
    |> connected()
  end

  # The menu's entries, once the server has sent them: until then a row's
  # menu and a cell's have no box.
  defp entries(conn, menu) do
    conn
    |> assert_has(~s|[id="#{menu}-content"] [role=menuitem]:not([aria-disabled])|)
    |> read("""
    [...document.querySelectorAll('[id="#{menu}-content"] [role=menuitem]')]
      .map(item => item.textContent.trim())
    """)
  end

  defp trigger(menu), do: ~s([id="#{menu}-trigger"])

  defp assert_open(conn, menu) do
    conn
    |> assert_has(~s([id="#{menu}"].dropdown-open))
    |> assert_has(~s(#{trigger(menu)}[aria-expanded=true]))
  end

  defp assert_shut(conn, menu) do
    conn
    |> refute_has(~s([id="#{menu}"].dropdown-open))
    |> assert_has(~s(#{trigger(menu)}[aria-expanded=false]))
  end

  describe "a row's menu, whose entries arrive from the server" do
    test "opens on its first entry by Enter, and its keys walk the entries", ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      conn = conn |> open_list(admin) |> press(trigger(row), "Enter") |> assert_open(row)

      [first | _] = items = entries(conn, row)
      assert length(items) > 1
      last = List.last(items)

      conn
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: first)
      |> press(":focus", "ArrowDown")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: Enum.at(items, 1))
      |> press(":focus", "End")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: last)
      # Past either end it wraps.
      |> press(":focus", "ArrowDown")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: first)
      |> press(":focus", "ArrowUp")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: last)
      |> press(":focus", "Home")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: first)
      # Escape closes it back onto its button.
      |> press(":focus", "Escape")
      |> assert_shut(row)
      |> assert_has("#{trigger(row)}:focus")
    end

    test "Tab closes it", ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      conn = conn |> open_list(admin) |> press(trigger(row), "Enter") |> assert_open(row)
      [first | _] = entries(conn, row)

      conn
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: first)
      |> press(":focus", "Tab")
      |> assert_shut(row)
    end

    test "opened by ↓ or ↑ asks the server for its entries", ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      # ↓ first, on a row whose entries were never sent. Once a menu was opened
      # the server keeps its entries, so a later ↑ would pass without asking.
      # The cell's test below covers ↑ on a fresh menu.
      conn = conn |> open_list(admin) |> press(trigger(row), "ArrowDown") |> assert_open(row)
      [first | _] = items = entries(conn, row)

      conn
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: first)
      |> press(":focus", "Escape")
      |> assert_shut(row)
      |> press(trigger(row), "ArrowUp")
      |> assert_open(row)
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus), text: List.last(items))
    end

    test "a click opens it without moving the focus into it, a second one shuts it", ctx do
      %{conn: conn, admin: admin, row: row} = ctx

      conn =
        conn
        |> open_list(admin)
        |> click(trigger(row))
        |> assert_open(row)
        |> assert_has(~s([id="#{row}-content"] [role=menuitem]))

      assert read(conn, "document.activeElement.id") == "#{row}-trigger"

      conn
      |> click(trigger(row))
      |> assert_shut(row)
    end

    # A row holds its button alone until it is opened, and the table draws
    # one box, in the row opened last.
    test "opens with no box drawn yet, and the next row opened takes the box", ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      other = product(name: unique("Menu lamp "), actor: admin)
      next = "#{other.id}-row-actions-dropdown"

      conn
      |> open_list(admin)
      |> refute_has("[id$='-row-actions-dropdown'] [data-menu-content]")
      |> click(trigger(row))
      |> assert_open(row)
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]))
      |> click(trigger(next))
      |> assert_shut(row)
      |> assert_open(next)
      |> assert_has(~s([id="#{next}-content"] [role=menuitem]))
      |> refute_has(~s([id="#{row}-content"]))
      |> press(trigger(next), "Escape")
      |> assert_shut(next)
      |> assert_has(~s(#{trigger(next)}:focus))
    end
  end

  describe "the list's menus together" do
    test "only one is open at a time, and a click outside shuts it", ctx do
      %{conn: conn, admin: admin, row: row} = ctx

      conn
      |> open_list(admin)
      |> click(trigger("export-menu"))
      |> assert_open("export-menu")
      |> click(trigger(row))
      |> assert_open(row)
      |> assert_shut("export-menu")
      |> click("#simple-search")
      |> assert_shut(row)
    end

    # A click that leaves the focus where it was, as in Safari, where a
    # clicked button does not take it: only the pointer says it was outside.
    test "a press outside shuts it even when the focus stays put", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> open_list(admin)
      |> click(trigger("export-menu"))
      |> assert_open("export-menu")
      |> tap(
        &read(&1, """
          document.getElementById("simple-search")
            .dispatchEvent(new PointerEvent("pointerdown", {bubbles: true})) || true
        """)
      )
      |> assert_shut("export-menu")
      |> assert_has("#{trigger("export-menu")}:focus")
    end

    test "a menu drawn with its entries opens onto the first by Space, the last by ↑", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> open_list(admin)
      |> press(trigger("export-menu"), " ")
      |> assert_open("export-menu")
      |> assert_has(~s([id="export-menu-content"] [role=menuitem]:focus), text: "Excel")
      |> press(":focus", "ArrowDown")
      |> assert_has(~s([id="export-menu-content"] [role=menuitem]:focus), text: "CSV")
      |> press(":focus", "Escape")
      |> assert_shut("export-menu")
      |> press(trigger("export-menu"), "ArrowUp")
      |> assert_open("export-menu")
      |> assert_has(~s([id="export-menu-content"] [role=menuitem]:focus), text: "CSV")
    end

    test "a cell's menu opens by Enter onto its first choice, which filters by the cell", ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"

      conn
      |> open_list(admin)
      |> press(trigger(cell), "Enter")
      |> assert_open(cell)
      |> assert_has(~s([id="#{cell}-content"] [data-cell-filter-choice=equals]:focus))
      |> press(":focus", "Enter")
      |> assert_shut(cell)
      |> assert_has("[data-filter-chip]", text: product.name)
    end

    test "a cell's menu opens by ↑ onto its last choice, once the server sends them", ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"
      conn = conn |> open_list(admin) |> press(trigger(cell), "ArrowUp") |> assert_open(cell)
      last = conn |> entries(cell) |> List.last()

      assert_has(conn, ~s([id="#{cell}-content"] [role=menuitem]:focus), text: last)
    end

    # A cell holds its button alone until it is opened, and the table draws
    # one box, in the cell opened last.
    test "a cell's menu opens with no box drawn yet, and the next cell opened takes the box",
         ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"
      next = "#{product.id}-cell-filter-price"

      conn
      |> open_list(admin)
      |> refute_has("[data-cell-filter] [data-menu-content]")
      |> click(trigger(cell))
      |> assert_open(cell)
      |> assert_has(~s([id="#{cell}-content"] [data-cell-filter-choice=equals]))
      |> click(trigger(next))
      |> assert_shut(cell)
      |> assert_open(next)
      |> assert_has(~s([id="#{next}-content"] [role=menuitem]))
      |> refute_has(~s([id="#{cell}-content"]))
      |> press(trigger(next), "Escape")
      |> assert_shut(next)
      |> assert_has(~s(#{trigger(next)}:focus))
    end
  end

  describe "a menu whose entries the server sends" do
    # The page's socket drops and joins again, as it does when a phone sleeps
    # or the server restarts. The join draws every menu without its entries.
    # Two frames after it, the hook's changes of classes have been applied.
    defp rejoin(conn), do: conn |> drop() |> join()

    defp drop(conn) do
      true =
        read(conn, """
        new Promise((resolve) => {
          liveSocket.disconnect()
          const poll = setInterval(() => {
            if (!document.querySelector("[data-phx-main].phx-connected")) {
              clearInterval(poll)
              resolve(true)
            }
          }, 20)
        })
        """)

      conn
    end

    defp join(conn) do
      true =
        read(conn, """
        new Promise((resolve) => {
          liveSocket.connect()
          const poll = setInterval(() => {
            if (document.querySelector("[data-phx-main].phx-connected")) {
              clearInterval(poll)
              requestAnimationFrame(() => requestAnimationFrame(() => resolve(true)))
            }
          }, 20)
        })
        """)

      conn
    end

    # A property, not an attribute: the join draws the element's attributes
    # as the server holds them, but keeps the element.
    defp mark_focus(conn) do
      true =
        read(conn, """
        (() => {
          const at = document.activeElement
          if (!at || at === document.body) return false
          at.heldFocus = true
          return true
        })()
        """)

      conn
    end

    defp blur(conn) do
      read(conn, "document.activeElement.blur()")
      conn
    end

    defp assert_focus_kept(conn) do
      assert read(conn, "document.activeElement.heldFocus === true")
      conn
    end

    # A click from a script moves no focus, as some assistive technology's
    # activation does not. The page holds the focus first, as it does under a
    # person's hands: a window without it matches no `:focus`.
    defp script_click(conn, selector) do
      read(conn, "document.querySelector(#{JSON.encode!(selector)}).click()")
      conn
    end

    test "a cell's menu left open is shut when the page joins again, and opens by one click",
         ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"

      conn
      |> open_list(admin)
      |> click(trigger(cell))
      |> assert_open(cell)
      |> assert_has(~s([id="#{cell}-content"] [data-cell-filter-choice=equals]))
      |> rejoin()
      |> assert_shut(cell)
      |> click(trigger(cell))
      |> assert_open(cell)
      |> assert_has(~s([id="#{cell}-content"] [data-cell-filter-choice=equals]))
    end

    test "a row's menu left open is shut when the page joins again, and opens by one click",
         ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      conn = conn |> open_list(admin) |> click(trigger(row)) |> assert_open(row)
      items = entries(conn, row)
      conn = conn |> rejoin() |> assert_shut(row) |> click(trigger(row)) |> assert_open(row)

      assert entries(conn, row) == items
    end

    # The join draws the menu without the entry that held the focus.
    test "a cell's menu left open on an entry hands the focus to its button when the page joins again",
         ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"

      conn
      |> open_list(admin)
      |> press(trigger(cell), "Enter")
      |> assert_has(~s([id="#{cell}-content"] [role=menuitem]:focus))
      |> rejoin()
      |> assert_shut(cell)
      |> assert_has(~s(#{trigger(cell)}:focus))
    end

    test "a row's menu left open on an entry hands the focus to its button when the page joins again",
         ctx do
      %{conn: conn, admin: admin, row: row} = ctx

      conn
      |> open_list(admin)
      |> press(trigger(row), "Enter")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus))
      |> rejoin()
      |> assert_shut(row)
      |> assert_has(~s(#{trigger(row)}:focus))
    end

    # The person moved the focus while the socket was down: the join leaves
    # it where they put it.
    test "a cell's menu left on an entry when the focus is clicked away keeps it away after the join",
         ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"

      conn
      |> open_list(admin)
      |> press(trigger(cell), "Enter")
      |> assert_has(~s([id="#{cell}-content"] [role=menuitem]:focus))
      |> drop()
      |> click("#simple-search")
      |> assert_has("#simple-search:focus")
      |> join()
      |> assert_shut(cell)
      |> assert_has("#simple-search:focus")
      |> refute_has(~s(#{trigger(cell)}:focus))
    end

    test "a row's menu left on an entry when the focus is clicked away keeps it away after the join",
         ctx do
      %{conn: conn, admin: admin, row: row} = ctx

      conn
      |> open_list(admin)
      |> press(trigger(row), "Enter")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus))
      |> drop()
      |> click("#simple-search")
      |> assert_has("#simple-search:focus")
      |> join()
      |> assert_shut(row)
      |> assert_has("#simple-search:focus")
      |> refute_has(~s(#{trigger(row)}:focus))
    end

    test "a cell's menu left on an entry when Tab moves the focus on keeps it there after the join",
         ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"

      conn
      |> open_list(admin)
      |> press(trigger(cell), "Enter")
      |> assert_has(~s([id="#{cell}-content"] [role=menuitem]:focus))
      |> drop()
      |> press(~s([id="#{cell}-content"] [role=menuitem]:focus), "Tab")
      |> assert_shut(cell)
      |> refute_has(~s(#{trigger(cell)}:focus))
      |> mark_focus()
      |> join()
      |> assert_shut(cell)
      |> assert_focus_kept()
      |> refute_has(~s(#{trigger(cell)}:focus))
    end

    test "a row's menu left on an entry when Tab moves the focus on keeps it there after the join",
         ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      # A row after it, so Tab lands on the page rather than leaving it.
      product(name: unique("Menu zip "), actor: admin)

      conn
      |> open_list(admin)
      |> press(trigger(row), "Enter")
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus))
      |> drop()
      |> press(~s([id="#{row}-content"] [role=menuitem]:focus), "Tab")
      |> assert_shut(row)
      |> refute_has(~s(#{trigger(row)}:focus))
      |> mark_focus()
      |> join()
      |> assert_shut(row)
      |> assert_focus_kept()
      |> refute_has(~s(#{trigger(row)}:focus))
    end

    # The person turns to another app while the socket is down, then comes
    # back with a click. `blur()` stands in for the window losing the focus:
    # no element takes it, as when the join removes the entry, so the menu
    # shuts and its button is still remembered when the click comes.
    for kind <- [:cell, :row] do
      test "a #{kind}'s menu shut by the window losing the focus keeps the focus where a click put it after the join",
           ctx do
        %{conn: conn, admin: admin, product: product, row: row} = ctx
        menu = if unquote(kind) == :cell, do: "#{product.id}-cell-filter-name", else: row

        conn
        |> open_list(admin)
        |> press(trigger(menu), "Enter")
        |> assert_has(~s([id="#{menu}-content"] [role=menuitem]:focus))
        |> drop()
        |> blur()
        |> assert_shut(menu)
        |> click("#simple-search")
        |> assert_has("#simple-search:focus")
        |> join()
        |> assert_has("#simple-search:focus")
        |> refute_has(~s(#{trigger(menu)}:focus))
      end
    end

    test "a cell's button says it is busy until its entries arrive", ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"
      conn = open_list(conn, admin)
      # Kept in the test's own browser context, which ends with the test.
      read(conn, "liveSocket.enableLatencySim(1500)")

      conn
      |> refute_has("[data-menu-trigger][aria-busy]")
      |> click(trigger(cell))
      |> assert_has(~s(#{trigger(cell)}[aria-busy=true]))
      |> assert_has(~s([id="#{cell}-content"] [role=menuitem]))
      |> refute_has("[data-menu-trigger][aria-busy]")
      # Opened again, it shows the entries it holds while it asks.
      |> press(trigger(cell), "Escape")
      |> click(trigger(cell))
      |> assert_open(cell)
      |> refute_has("[data-menu-trigger][aria-busy]")
    end

    test "a row's button says it is busy until its entries arrive", ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      conn = open_list(conn, admin)
      # Kept in the test's own browser context, which ends with the test.
      read(conn, "liveSocket.enableLatencySim(1500)")

      conn
      |> click(trigger(row))
      |> assert_has(~s(#{trigger(row)}[aria-busy=true]))
      |> assert_has(~s|[id="#{row}-content"] [role=menuitem]|)
      |> refute_has("[data-menu-trigger][aria-busy]")
    end

    test "a cell's button is busy no longer once its menu is shut before the entries arrive",
         ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"
      conn = open_list(conn, admin)
      # Kept in the test's own browser context, which ends with the test.
      read(conn, "liveSocket.enableLatencySim(1500)")

      conn
      |> click(trigger(cell))
      |> assert_has(~s(#{trigger(cell)}[aria-busy=true]))
      |> press(trigger(cell), "Escape")
      |> assert_shut(cell)
      |> refute_has("[data-menu-trigger][aria-busy]")
    end

    test "a row's button is busy no longer once its menu is shut before the entries arrive",
         ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      conn = open_list(conn, admin)
      # Kept in the test's own browser context, which ends with the test.
      read(conn, "liveSocket.enableLatencySim(1500)")

      conn
      |> click(trigger(row))
      |> assert_has(~s(#{trigger(row)}[aria-busy=true]))
      |> press(trigger(row), "Escape")
      |> assert_shut(row)
      |> refute_has("[data-menu-trigger][aria-busy]")
    end

    test "a cell's menu opened while another cell's entry holds the focus stays open", ctx do
      %{conn: conn, admin: admin, product: product} = ctx
      cell = "#{product.id}-cell-filter-name"
      next = "#{product.id}-cell-filter-price"

      conn
      |> open_list(admin)
      |> click("#simple-search")
      |> script_click(trigger(cell))
      |> assert_has(~s([id="#{cell}-content"] [role=menuitem]:focus))
      |> script_click(trigger(next))
      |> assert_has(~s([id="#{next}-content"] [role=menuitem]:focus))
      |> assert_open(next)
      |> assert_shut(cell)
    end

    test "a row's menu opened while another row's entry holds the focus stays open", ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      other = product(name: unique("Menu tarp "), actor: admin)
      next = "#{other.id}-row-actions-dropdown"

      conn
      |> open_list(admin)
      |> click("#simple-search")
      |> script_click(trigger(row))
      |> assert_has(~s([id="#{row}-content"] [role=menuitem]:focus))
      |> script_click(trigger(next))
      |> assert_has(~s|[id="#{next}-content"] [role=menuitem]:not([aria-disabled]):focus|)
      |> assert_open(next)
      |> assert_shut(row)
    end
  end

  describe "the Filter panel" do
    test "keeps open while Tab walks into it, and Escape shuts it onto its button", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> open_list(admin)
      |> click(trigger("filters-menu"))
      |> assert_has(~s([id="filters-menu"].dropdown-open))
      |> assert_has(~s(#{trigger("filters-menu")}[aria-expanded=true]))
      |> press(trigger("filters-menu"), "Tab")
      |> assert_has(~s([id="filters-menu-content"] input[type=checkbox]:focus))
      |> assert_has(~s([id="filters-menu"].dropdown-open))
      |> press(":focus", "Escape")
      |> refute_has(~s([id="filters-menu"].dropdown-open))
      |> assert_has(~s(#{trigger("filters-menu")}[aria-expanded=false]:focus))
    end

    test "shuts when the focus leaves it", ctx do
      %{conn: conn, admin: admin} = ctx

      conn
      |> open_list(admin)
      |> click(trigger("filters-menu"))
      |> assert_has(~s([id="filters-menu"].dropdown-open))
      |> press(trigger("filters-menu"), "Tab")
      |> assert_has(~s([id="filters-menu-content"] input[type=checkbox]:focus))
      # Its one box is its last stop.
      |> press(":focus", "Tab")
      |> refute_has(~s([id="filters-menu"].dropdown-open))
    end
  end

  describe "layout" do
    # The left and right of each open menu's box, and of the area that shows it:
    # the window, narrowed by every ancestor that clips overflow, such as the
    # list's card.
    defp box(conn, menu) do
      read(conn, """
      (() => {
        const content = document.getElementById("#{menu}-content")
        const box = content.getBoundingClientRect()
        let start = 0, end = window.innerWidth
        for (let node = content.parentElement; node; node = node.parentElement) {
          if (getComputedStyle(node).overflowX === "visible") continue
          const clip = node.getBoundingClientRect()
          start = Math.max(start, clip.left)
          end = Math.min(end, clip.right)
        }
        return {menu: "#{menu}", left: box.left, right: box.right, start, end}
      })()
      """)
    end

    defp assert_on_screen(
           %{"left" => left, "right" => right, "start" => start, "end" => stop} = box
         ) do
      assert left >= start, inspect(box)
      assert right <= stop, inspect(box)
    end

    test "a row's menu and Export open inside the window", ctx do
      %{conn: conn, admin: admin, row: row} = ctx
      conn = open_list(conn, admin)

      for menu <- [row, "export-menu"] do
        conn
        |> click(trigger(menu))
        |> assert_open(menu)
        |> box(menu)
        |> assert_on_screen()
      end
    end

    @tag browser_context_opts: [viewport: %{width: 390, height: 844}]
    test "on a phone, a row's menu opens inside the window", ctx do
      %{conn: conn, admin: admin, row: row} = ctx

      conn
      |> open_list(admin)
      |> click(trigger(row))
      |> assert_open(row)
      |> box(row)
      |> assert_on_screen()
    end

    @tag browser_context_opts: [viewport: %{width: 390, height: 844}]
    test "on a phone, Export, Actions and Filter open inside the window", ctx do
      %{conn: conn, admin: admin, product: product} = ctx

      conn =
        conn
        |> open_list(admin)
        |> click("#select_row_#{product.id}")
        |> assert_has("#bulk-actions-menu")

      for menu <- ["export-menu", "bulk-actions-menu", "filters-menu"] do
        conn
        |> click(trigger(menu))
        |> assert_open(menu)
        |> box(menu)
        |> assert_on_screen()
      end
    end

    # A button narrower than its box leaves too little room beside it. Actions,
    # between Export and Filter, is narrowed here, so its box would run past the
    # card's start (left in English, right in Arabic) unless it slides back.
    @tag browser_context_opts: [viewport: %{width: 390, height: 844}]
    test "on a phone, a box wider than the room beside its button slides into view", ctx do
      %{conn: conn, admin: admin, product: product} = ctx

      conn =
        conn
        |> open_list(admin)
        |> click("#select_row_#{product.id}")
        |> assert_has("#bulk-actions-menu")

      read(conn, ~s|document.getElementById("bulk-actions-menu-trigger").style.width = "40px"|)

      conn
      |> click(trigger("bulk-actions-menu"))
      |> assert_open("bulk-actions-menu")
      |> box("bulk-actions-menu")
      |> assert_on_screen()
    end

    # A list with no Export, where Filter comes first: the example always
    # offers Export, so the page drops it.
    @tag browser_context_opts: [viewport: %{width: 390, height: 844}]
    test "on a phone, the first menu opens inside the window", ctx do
      %{conn: conn, admin: admin} = ctx
      conn = open_list(conn, admin)
      read(conn, ~s|document.getElementById("export-menu").remove()|)

      conn
      |> click(trigger("filters-menu"))
      |> assert_open("filters-menu")
      |> box("filters-menu")
      |> assert_on_screen()
    end
  end
end
