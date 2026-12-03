defmodule AshQuick.LiveView.Components.Menu do
  @moduledoc false
  use Phoenix.Component

  # Every AshQuick dropdown: a row's actions, a cell's filter entries, the
  # list's Export and Actions, its saved filters, and a details page's More
  # actions. Only its button opens it: it is a daisyUI dropdown held shut by
  # `dropdown-close` and opened by `dropdown-open`, so tabbing past the button
  # does not open it.
  #
  # Its box takes focus (`tabindex="-1"`) when a click inside lands on nothing
  # focusable, so that click keeps it open.
  #
  # The keys follow WAI-ARIA's menu button pattern. Enter, Space or ↓ on the
  # button opens it on its first entry, ↑ on its last. ↓ and ↑ move between
  # entries, Home and End go to either end, and Escape closes it and focuses the
  # button. Tab, a click outside, focus leaving it and picking an entry close it
  # too.
  #
  # The page joining again after its socket dropped closes the open menu: the
  # join draws a menu without the entries the server sent it. The focus goes to
  # the menu's button, unless it is on something outside the menu.
  #
  # An open box that runs past the window, or past an ancestor that clips its
  # overflow, slides sideways back into view.
  #
  # `kind: :panel` is a disclosure, for a box of checkboxes: the button says
  # whether it is open, Escape closes it, and Tab walks its contents.
  #
  # The caller marks the entries: `role="menuitem"` on what is clicked and
  # `role="none"` on its `<li>`. A disabled entry (`aria-disabled`) is skipped.
  # When the button asks the server for the entries (`phx-click` on the
  # trigger), they arrive after it opens, and the first or last is focused then.
  # ↓ and ↑ open a shut menu by clicking its button, so they ask for the entries
  # too.
  #
  # `drawn: false` draws the button without its box, for a menu a page holds
  # very many of: a list draws one per row and per filterable cell, and a shut
  # box in each would make a row several times heavier. The caller draws the
  # box for the one menu whose entries it holds, and the hook opens a menu
  # whether or not its box is there yet. While such a menu is open with no box,
  # its button carries `aria-busy="true"`. The hook sets it on that one button,
  # so no row or cell draws the attribute.

  @doc """
  The hook a page's section carries so its menus answer: one for all of
  them, rather than one each. The section needs an id.
  """
  def hook, do: "AshQuick.LiveView.Components.Menu.Menus"

  attr :id, :string, required: true
  attr :class, :any, default: nil, doc: "the wrapper's classes, such as `dropdown-end`"
  attr :trigger_class, :any, default: "btn btn-outline btn-sm"
  attr :content_class, :any, required: true
  attr :kind, :atom, values: [:menu, :panel], default: :menu
  attr :label, :string, default: nil, doc: "the button's name, when its content does not give one"
  attr :title, :string, default: nil

  attr :on_open, :any,
    default: nil,
    doc: "the button's `phx-click`: an event name or a `JS` command"

  attr :trigger_attrs, :list, default: [], doc: "more attributes for the button"

  attr :drawn, :boolean,
    default: true,
    doc: "whether the box is drawn. `false` leaves the button alone in the wrapper"

  attr :rest, :global, doc: "attributes for the wrapper"

  slot :trigger, required: true
  slot :inner_block, required: true

  def menu(assigns) do
    ~H"""
    <div
      id={@id}
      class={["dropdown dropdown-close", @class]}
      data-menu={@kind}
      {@rest}
    >
      <button
        type="button"
        id={"#{@id}-trigger"}
        class={@trigger_class}
        aria-haspopup={@kind == :menu && "menu"}
        aria-expanded="false"
        aria-controls={@drawn && "#{@id}-content"}
        aria-label={@label}
        title={@title}
        phx-click={@on_open}
        data-menu-trigger
        {@trigger_attrs}
      >
        {render_slot(@trigger)}
      </button>
      <.content
        :if={@drawn}
        id={"#{@id}-content"}
        kind={@kind}
        class={@content_class}
        trigger={"#{@id}-trigger"}
      >
        {render_slot(@inner_block)}
      </.content>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Menus">
      // One hook for every menu on a page, on the page's section
      // (`Menu.hook/0`), its listeners delegated from there: a list holds a
      // menu per row and per filterable cell, thousands on a long page, and a
      // hook each would cost a mount and a page-wide listener each.
      //
      // A menu may have no box yet (`drawn: false`): it opens all the same,
      // and its box shows when the server draws it. Until then its button
      // is `aria-busy`, which tells assistive technology what the button's
      // pulse shows.
      //
      // A menu is opened and closed through `js()`, so its state outlives
      // the server's patches of it, which always render it shut. `js()`
      // changes a class on the next frame, so which menu is open is held
      // here, by id, and an entry is focused a frame later, once it shows.
      // One menu is open at a time.
      //
      // An entry picked hands the focus back to the menu's button, but what
      // it did may draw the button's row again, the new button in place of
      // the focused one. The button's id is kept for a moment, so the focus
      // goes back to the one drawn in its place.
      export default {
        mounted() {
          this.openId = null
          this.busyId = null
          this.dropped = null
          this.arrowed = null
          this.el.addEventListener("click", (event) => this.clicked(event))
          this.el.addEventListener("keydown", (event) => this.keydown(event))
          // Only focus leaving the open menu closes it. A `focusout` also
          // comes from an entry the server removed from another menu's box,
          // after the open menu took that one's place.
          this.el.addEventListener("focusout", (event) => {
            const menu = this.openMenu()
            if (!menu || !menu.contains(event.target)) return
            if (menu.contains(event.relatedTarget)) return
            // No element took the focus: the entry that held it may have
            // been removed, so `reconnected()` may still hand the focus to
            // the button.
            this.close(menu, false, !event.relatedTarget)
          })
          this.outside = (event) => {
            const menu = this.openMenu()
            if (menu && !menu.contains(event.target)) this.close(menu, false)
          }
          document.addEventListener("pointerdown", this.outside)
          this.observer = new MutationObserver(() => this.patched())
          this.observer.observe(this.el, {childList: true, subtree: true})
        },
        destroyed() {
          document.removeEventListener("pointerdown", this.outside)
          this.observer.disconnect()
        },
        // The join after a dropped socket draws every menu as the server
        // holds it after a mount: without the entries it sent before. A menu
        // left open would show none, and its button's next click would only
        // close it, so it is closed. The join also removes the entry that
        // held the focus, which leaves the focus on the page's body: it
        // goes to the menu's button, unless the person moved it since.
        disconnected() {
          const menu = this.openMenu()
          const inside = menu && menu.contains(document.activeElement)
          this.dropped = inside ? this.trigger(menu).id : null
        },
        reconnected() {
          const menu = this.openMenu()
          const at = document.activeElement
          const lost = !at || at === document.body
          const dropped = this.dropped
          if (menu) this.close(menu, lost || menu.contains(at))
          else if (dropped && lost) document.getElementById(dropped)?.focus()
          this.dropped = null
        },
        menuOf(node) { return node instanceof Element ? node.closest("[data-menu]") : null },
        openMenu() {
          const menu = this.openId && document.getElementById(this.openId)
          return menu && this.el.contains(menu) ? menu : null
        },
        trigger(menu) { return menu.querySelector(":scope > [data-menu-trigger]") },
        content(menu) { return menu.querySelector(":scope > [data-menu-content]") },
        items(menu) {
          return [...(this.content(menu)?.querySelectorAll("[role=menuitem]") || [])]
            .filter((item) => item.getAttribute("aria-disabled") !== "true")
        },
        clicked(event) {
          const menu = this.menuOf(event.target)
          if (!menu) return
          if (event.target.closest("[data-menu-trigger]")) {
            // A click from Enter or Space carries no pointer, `detail` 0:
            // the keyboard opens onto the first entry.
            const arrowed = this.arrowed
            this.arrowed = null
            if (this.openMenu() === menu) this.close(menu, false)
            else this.open(menu, arrowed || (event.detail === 0 ? "first" : null))
          } else if (menu.dataset.menu === "menu" && event.target.closest("[role=menuitem]")) {
            this.picked = {id: this.trigger(menu).id, at: Date.now()}
            this.close(menu, true)
          }
        },
        keydown(event) {
          const menu = this.menuOf(event.target)
          if (!menu) return
          const open = this.openMenu() === menu
          if (event.key === "Escape" && open) {
            event.preventDefault()
            event.stopPropagation()
            this.close(menu, true)
            return
          }
          if (menu.dataset.menu !== "menu") return
          if (event.target.closest("[data-menu-trigger]")) {
            if (event.key === "ArrowDown" || event.key === "ArrowUp") {
              event.preventDefault()
              const focus = event.key === "ArrowDown" ? "first" : "last"
              // A shut menu opens through its button's click, as Enter and
              // Space open it, so the click's `phx-click` asks the server
              // for the entries of a menu drawn without them.
              if (open) this.open(menu, focus)
              else { this.arrowed = focus; this.trigger(menu).click() }
            }
            return
          }
          const items = this.items(menu)
          const at = items.indexOf(document.activeElement)
          if (at < 0) return
          const to = {
            ArrowDown: (at + 1) % items.length,
            ArrowUp: (at - 1 + items.length) % items.length,
            Home: 0,
            End: items.length - 1
          }[event.key]
          if (to !== undefined) {
            event.preventDefault()
            items[to].focus()
          } else if (event.key === "Tab") {
            this.close(menu, false)
          }
        },
        open(menu, focus) {
          const other = this.openMenu()
          if (other && other !== menu) this.close(other, false)
          if (other !== menu) {
            this.openId = menu.id
            this.js().removeClass(menu, "dropdown-close")
            this.js().addClass(menu, "dropdown-open")
            this.js().setAttribute(this.trigger(menu), "aria-expanded", "true")
          }
          this.busy(menu)
          this.pending = focus
          requestAnimationFrame(() => {
            this.fit(menu)
            this.arrived()
          })
        },
        close(menu, refocus, keepDropped) {
          if (!keepDropped) this.dropped = null
          if (this.openId === menu.id) {
            this.openId = null
            this.pending = null
          }
          this.js().removeClass(menu, "dropdown-open")
          this.js().addClass(menu, "dropdown-close")
          this.js().setAttribute(this.trigger(menu), "aria-expanded", "false")
          this.busy(menu)
          const content = this.content(menu)
          if (content) this.js().removeAttribute(content, "style")
          if (refocus) this.trigger(menu).focus()
        },
        // The button of the open menu is busy while its box is yet to be
        // drawn. Which button is marked is held here, not read from the
        // page, because `js()` changes an attribute a frame later.
        busy(menu) {
          const waits = this.openId === menu.id && !this.content(menu)
          if (waits === (this.busyId === menu.id)) return
          this.busyId = waits ? menu.id : null
          if (waits) this.js().setAttribute(this.trigger(menu), "aria-busy", "true")
          else this.js().removeAttribute(this.trigger(menu), "aria-busy")
        },
        patched() {
          const menu = this.openMenu()
          if (menu) this.busy(menu)
          if (menu) this.fit(menu)
          this.arrived()
          this.reclaim()
        },
        // Slides an open box sideways into the part of the page that shows
        // it: the window, narrowed by every ancestor that clips what
        // overflows it, such as a list's card. A box that opens from its
        // button's edge can run past it when it is wider than the room on
        // that side, which hangs on the button's width and so on the
        // language and the font. Where the box is wider than the room on
        // both sides, its start edge stays in view.
        fit(menu) {
          const content = this.content(menu)
          if (!content) return
          const shift = parseFloat(content.style.translate) || 0
          const box = content.getBoundingClientRect()
          if (box.width === 0) return
          const left = box.left - shift, right = box.right - shift
          let start = 0, end = document.documentElement.clientWidth
          for (let node = menu.parentElement; node; node = node.parentElement) {
            if (getComputedStyle(node).overflowX === "visible") continue
            const clip = node.getBoundingClientRect()
            start = Math.max(start, clip.left)
            end = Math.min(end, clip.right)
          }
          let dx = 0
          if (right > end) dx = end - right
          if (left + dx < start) dx = start - left
          const rtl = getComputedStyle(content).direction === "rtl"
          if (right - left > end - start && rtl) dx = end - right
          dx = dx < 0 ? Math.floor(dx) : Math.ceil(dx)
          if (dx === shift) return
          if (dx === 0) this.js().removeAttribute(content, "style")
          else this.js().setAttribute(content, "style", `translate: ${dx}px 0`)
        },
        // Focuses the entry asked for once there is one: at once for a menu
        // drawn with its entries, on the server's reply for one that is not.
        arrived() {
          const menu = this.pending && this.openMenu()
          if (!menu) return
          const items = this.items(menu)
          if (items.length === 0) return
          const item = this.pending === "last" ? items[items.length - 1] : items[0]
          item.focus()
          // The server can answer before the frame that shows the box, and
          // an entry that does not show takes no focus: `open()` asks again
          // on that frame.
          if (document.activeElement === item) this.pending = null
        },
        reclaim() {
          const picked = this.picked
          if (!picked) return
          if (Date.now() - picked.at > 5000) { this.picked = null; return }
          const at = document.activeElement
          if (at && at !== document.body && at.isConnected) return
          const trigger = document.getElementById(picked.id)
          if (trigger && this.el.contains(trigger)) {
            this.picked = null
            trigger.focus({preventScroll: true})
          }
        }
      }
    </script>
    """
  end

  attr :id, :string, required: true
  attr :kind, :atom, required: true
  attr :class, :any, required: true
  attr :trigger, :string, required: true
  slot :inner_block, required: true

  defp content(assigns) do
    assigns
    |> assign(
      :box,
      "bg-base-300 rounded-box z-10 shadow-[0_2px_15px_rgba(0,0,0,0.3)] border border-base-content/10"
    )
    |> drawn()
  end

  defp drawn(%{kind: :menu} = assigns) do
    ~H"""
    <ul
      id={@id}
      role="menu"
      aria-labelledby={@trigger}
      tabindex="-1"
      class={["dropdown-content outline-none", @box, @class]}
      data-menu-content
    >
      {render_slot(@inner_block)}
    </ul>
    """
  end

  defp drawn(assigns) do
    ~H"""
    <div
      id={@id}
      tabindex="-1"
      class={["dropdown-content outline-none", @box, @class]}
      data-menu-content
    >
      {render_slot(@inner_block)}
    </div>
    """
  end
end
