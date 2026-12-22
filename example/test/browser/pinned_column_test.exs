defmodule ExampleWeb.Browser.PinnedColumnTest do
  @moduledoc """
  A list's last column, with a row's open link and its actions menu, stays
  pinned to the table's end while the table scrolls sideways, so a row can be
  opened on a screen narrower than the table. The end is the right in English
  and the left in Arabic.
  """
  use ExampleWeb.BrowserCase,
    parameterize: [%{locale: :en}, %{locale: :ar}]

  @moduletag browser_context_opts: [viewport: %{width: 390, height: 844}]

  setup %{locale: locale} do
    %{admin: admin} = roles()
    admin = Ash.update!(admin, %{locale: locale}, authorize?: false)
    products = for _ <- 1..3, do: product(name: unique("Pinned tent "), actor: admin)
    %{admin: admin, products: products}
  end

  defp open_list(conn, admin) do
    conn
    |> log_in(admin)
    |> visit("/products")
    |> connected()
  end

  defp link(product), do: ~s([id="#{product.id}"] td:last-child a)

  # Whether the element is inside the window and the table's scroll box, and
  # is what a pointer at its centre lands on, so nothing covers it.
  defp reachable?(conn, selector) do
    read(conn, """
    (() => {
      const el = document.querySelector(#{JSON.encode!(selector)})
      const r = el.getBoundingClientRect()
      const scroller = el.closest(".overflow-x-auto").getBoundingClientRect()
      const inside = r.left >= Math.max(0, scroller.left) &&
        r.right <= Math.min(window.innerWidth, scroller.right)
      const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)
      return inside && (hit === el || el.contains(hit))
    })()
    """)
  end

  defp scroll_table(conn, to) do
    read(conn, """
    (() => {
      const scroller = document.querySelector("#table-form .overflow-x-auto")
      scroller.scrollLeft = #{to} * (scroller.scrollWidth - scroller.clientWidth)
      return scroller.scrollWidth > scroller.clientWidth
    })()
    """)
  end

  test "a row's open link stays on screen while the table scrolls", ctx do
    %{conn: conn, admin: admin, products: [product | _]} = ctx
    conn = open_list(conn, admin)

    # In Arabic the table scrolls toward negative numbers.
    for to <- [0, 0.5, 1, -0.5, -1] do
      assert scroll_table(conn, to), "the table should be wider than a phone"
      assert reachable?(conn, link(product)), "scrolled to #{to}"
    end

    conn
    |> click(link(product))
    |> assert_has("#details-menus", text: product.name)
  end

  test "an inactive row's pinned cell hides what scrolls under it", ctx do
    %{conn: conn, admin: admin, products: [product | _]} = ctx
    Ash.Seed.update!(product, %{active: false})
    conn = open_list(conn, admin)

    assert %{"opacity" => "1", "background" => background} =
             read(conn, """
             (() => {
               let opacity = 1
               const cell = document.querySelector(#{JSON.encode!(link(product))}).closest("td")
               for (let node = cell; node; node = node.parentElement) {
                 opacity *= parseFloat(getComputedStyle(node).opacity)
               }
               return {opacity: String(opacity), background: getComputedStyle(cell).backgroundColor}
             })()
             """)

    refute background =~ ~r/rgba\(.*, 0\)|transparent/

    # Still dimmed: what the cell shows is, the cell is not.
    assert read(
             conn,
             "getComputedStyle(document.querySelector(#{JSON.encode!(link(product))})).opacity"
           ) ==
             "0.5"

    for to <- [0.5, -0.5] do
      scroll_table(conn, to)
      assert reachable?(conn, link(product))
    end
  end

  # Each pinned cell stacks on its own, so the rows below an open menu would
  # cover its box unless its cell is raised. An inactive row dims what its
  # cells show, and a dimmed element that held the box would make it
  # see-through. A cell's filter menu in the table's first half opens toward
  # the pinned column.
  for {menu, suffix} <- [{"row", "row-actions-dropdown"}, {"cell", "cell-filter-name"}],
      active? <- [true, false] do
    test "a #{menu}'s menu opens over the pinned cells below it (active: #{active?})", ctx do
      %{conn: conn, admin: admin, products: products} = ctx
      for product <- products, do: Ash.Seed.update!(product, %{active: unquote(active?)})
      conn = open_list(conn, admin)

      top = read(conn, "document.querySelector('#table-form tbody tr[id]').id")
      menu = "#{top}-#{unquote(suffix)}"

      conn
      |> click(~s([id="#{menu}-trigger"]))
      |> assert_has(~s([id="#{menu}-content"] [role=menuitem]))

      entries =
        read(conn, """
        // The box fades in: wait for its transition before reading opacities.
        Promise.all(document.getAnimations().map(a => a.finished)).then(() =>
        [...document.querySelectorAll('[id="#{menu}-content"] [role=menuitem]')].map(el => {
          const r = el.getBoundingClientRect()
          const y = r.top + r.height / 2
          const shown = [0.1, 0.5, 0.9].every(x => {
            const hit = document.elementFromPoint(r.left + x * r.width, y)
            return hit === el || el.contains(hit)
          })
          let opacity = 1
          for (let node = el; node; node = node.parentElement) {
            opacity *= parseFloat(getComputedStyle(node).opacity)
          }
          return {text: el.textContent.trim(), shown: shown && opacity === 1}
        }))
        """)

      assert Enum.reject(entries, & &1["shown"]) == []
    end
  end
end
