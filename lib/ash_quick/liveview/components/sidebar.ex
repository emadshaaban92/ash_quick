defmodule AshQuick.LiveView.Components.Sidebar do
  @moduledoc """
  The nav drawn as a sidebar: a heading for each group the viewer may open,
  the entries under it, and a mark on the entry of the current page.

  It knows nothing about resources or domains. An entry is a path, so a
  scan page and a dashboard sit beside a QuickView, and a group can span
  several domains. `AshQuick.LiveView.Components.NavGrid` draws the same
  sections as tiles.

  A group that declares one path gets a tile in the grid but no heading in
  the sidebar, because the heading would repeat its only link. This depends
  on what the group declares, not on what is left after filtering. A viewer
  who may open one page of Settings still sees the Settings heading, so the
  sidebar has the same shape for every viewer.

  The host's layout draws it, not a view, because every page needs the same
  nav. So it needs only the current path. It marks the entry that path is
  under, by the same prefix rule the nav uses everywhere: `/products/123`
  marks Products.

  The layout that `mix igniter.install ash_quick` generates draws it beside
  every page, except a page that sets `sidebar: false`. From the `lg`
  breakpoint up, the sidebar stays open and the page is moved over by its
  width. Below that, a toggle opens it as a drawer. It sits below a fixed
  top bar of the height that layout uses.

      <.sidebar scope={@scope} current_path={@current_path} params={assigns[:params]} />
      <div class="h-full lg:ms-64">{@inner_content}</div>
  """
  use Phoenix.Component
  use Gettext, backend: AshQuick.Gettext

  import AshQuick.Components

  alias AshQuick.LiveView.URLParams
  alias AshQuick.Nav
  alias Phoenix.LiveView.JS

  attr :scope, :any,
    required: true,
    doc: "The page's scope. Only the entries its access control grants are drawn."

  attr :current_path, :string,
    required: true,
    doc: """
    The path being served, which marks the entry it falls under. The layout
    reads it off an assign a `handle_params` hook keeps current.
    """

  attr :params, :any,
    default: nil,
    doc: """
    The list params of the page being served, when it has any. The marked entry
    links back to itself carrying them, so returning to a list from one of its
    records keeps the filters. A page with no list state passes nothing.
    """

  @doc "The nav as a sidebar, with the entry the page is under marked."
  def sidebar(assigns) do
    assigns =
      assigns
      |> assign(:sections, assigns.scope |> Nav.Info.sections() |> with_rules())
      |> assign(:list_params, list_params(assigns.params))

    ~H"""
    <button
      type="button"
      phx-click={toggle_sidebar()}
      class="lg:hidden fixed top-[4.5rem] sm:top-[5.25rem] start-3 z-50 btn btn-sm btn-ghost btn-square bg-base-100 shadow-sm border border-base-300 print:hidden"
      aria-label={gettext("Toggle sidebar")}
      id="sidebar-toggle"
    >
      <.icon name="hero-bars-3" class="w-5 h-5" />
    </button>
    <div
      id="sidebar-backdrop"
      phx-click={toggle_sidebar()}
      class="hidden fixed inset-0 z-30 bg-base-content/30 lg:hidden"
    />
    <%!-- Bounded by `bottom-0`, not `h-full`: height on a fixed element resolves
    against the viewport, so `h-full` under a `top-*` offset hangs that much of
    the scroll container below the fold, where its last entries cannot be
    scrolled to at all. --%>
    <%!-- The closed state is mobile-scoped so nothing has to outrank it at `lg`:
    `rtl:` compiles to a zero-specificity `:where()` and `lg:` to a media query,
    so a desktop `translate-x-0` ties with the RTL rule and loses on source
    order, hiding the sidebar exactly where it is meant to stay pinned. --%>
    <aside
      id="default-sidebar"
      class="fixed top-16 sm:top-20 bottom-0 start-0 z-40 w-64 transition-transform max-lg:-translate-x-full max-lg:rtl:translate-x-full"
      aria-label={gettext("Sidenav")}
    >
      <div class="overflow-y-auto py-5 px-3 h-full bg-base-100 border-e border-base-300">
        <ul class="menu w-full p-0 gap-1">
          <%= for {section, rule} <- @sections do %>
            <li :if={rule} class="mt-2 mb-1 border-t border-base-300" aria-hidden="true"></li>
            <li :if={heading?(section)} class="menu-title flex flex-row items-center gap-2">
              <.nav_icon icon={section.group.icon} class="w-4 h-4" />
              {section.group.label}
            </li>
            <li :for={entry <- section.entries}>
              <%!-- Patching keeps the list params, but only the view that owns
              them can answer one; every other page navigates to itself. A
              patch keeps this drawer, so the entry shuts it itself. --%>
              <.link
                :if={marked?(entry, @current_path) and @list_params}
                patch={URLParams.full_path(entry.path, @list_params)}
                phx-click={close_sidebar()}
                class="bg-base-300 hover:bg-base-200"
              >
                <.nav_icon icon={entry.icon} class="w-6 h-6 text-base-content/60" />
                {entry.label}
              </.link>
              <.link
                :if={marked?(entry, @current_path) and is_nil(@list_params)}
                navigate={entry.path}
                phx-click={close_sidebar()}
                class="bg-base-300 hover:bg-base-200"
              >
                <.nav_icon icon={entry.icon} class="w-6 h-6 text-base-content/60" />
                {entry.label}
              </.link>
              <.link
                :if={not marked?(entry, @current_path)}
                navigate={entry.path}
                phx-click={close_sidebar()}
              >
                <.nav_icon
                  icon={entry.icon}
                  class="w-6 h-6 text-base-content/60 transition duration-75 group-hover:text-base-content"
                />
                {entry.label}
              </.link>
            </li>
          <% end %>
        </ul>
      </div>
    </aside>
    """
  end

  # A section without a heading gets a rule above it. Sections without headings
  # that follow each other share one rule.
  defp with_rules(sections) do
    [nil | sections]
    |> Enum.zip(sections)
    |> Enum.map(fn {previous, section} -> {section, rule?(previous, section)} end)
  end

  defp rule?(nil, _section), do: false
  defp rule?(previous, section), do: not heading?(section) and heading?(previous)

  defp heading?(%{group: nil}), do: false
  defp heading?(%{group: group}), do: length(group.paths) > 1

  # An entry owns the paths under it, so a record marks its list and
  # `/scan/history` marks Scan.
  defp marked?(_entry, nil), do: false
  defp marked?(entry, current_path), do: Nav.Info.allowed?(current_path, [entry.path])

  # The layout passes whatever the page calls `params`. Only a QuickView list's
  # is list state. Any other page marks its entry with a plain link.
  defp list_params(%URLParams{} = params), do: URLParams.to_list_params(params)
  defp list_params(_params), do: nil

  # An entry closes the drawer and does not toggle it. From `lg` up the sidebar
  # is pinned open, and a toggle there would leave it "open" for the next time
  # the window narrows.
  defp close_sidebar do
    JS.add_class("hidden", to: "#sidebar-backdrop")
    |> JS.add_class("max-lg:-translate-x-full max-lg:rtl:translate-x-full",
      to: "#default-sidebar"
    )
    |> JS.remove_class("translate-x-0", to: "#default-sidebar")
  end

  defp toggle_sidebar do
    JS.toggle_class("hidden", to: "#sidebar-backdrop")
    |> JS.toggle_class("max-lg:-translate-x-full max-lg:rtl:translate-x-full",
      to: "#default-sidebar"
    )
    |> JS.toggle_class("translate-x-0", to: "#default-sidebar")
  end
end
