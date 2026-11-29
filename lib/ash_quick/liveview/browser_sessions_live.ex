defmodule AshQuick.LiveView.BrowserSessionsLive do
  @moduledoc """
  A page that lists the browser tabs signed in right now: whose each tab
  is, and which page it is on.

  A browser session is not stored (see `AshQuick.BrowserSession`). So this
  page reads `AshQuick.BrowserSessionPresence`, not the database, and
  follows its joins and leaves. A tab that closes or disconnects leaves the
  list by itself.

  The page is for support. When a person is stuck on a page, find them
  here: their tabs, the page each one is on, and two ways to go and see
  it. Tabs that impersonate are in the same list, marked, with a control
  that ends the impersonation.

  The host adds a route for it, inside a `live_session` that assigns
  `scope`:

      live "/browser_sessions", AshQuick.LiveView.BrowserSessionsLive, :index

  The host also supervises `AshQuick`, which starts
  `AshQuick.BrowserSessionPresence`.

  Each row links the person at the tab to `/profile/:id`. A host that wants
  these links to work serves its actor resource there.

  ## Who sees what, and who may do what

  The page asks three questions, in this order.

  **May this actor open the page?** Only an actor who may impersonate
  somebody: the `:impersonate` policy is checked with no record named.
  Everyone else is refused.

  **Whose tabs do they see?** Only the tabs of people they may read. A row
  shows who is at the tab, where they signed in from, and the full path
  they are on. The path holds their searches and the ids of what they
  opened, so it is shown only to a viewer who could read that person
  anyway.

  The page reads the actor resource for the people at the registered tabs.
  The read runs under the viewer's own scope, with its tenant, and with the
  source `AshQuick.browser_sessions_source/0`. A tab is listed only when
  the read returns both the person at it and the person it acts as. So:

    * A tenant's admin sees the tabs of their own tenant only.
    * A host whose read policies hide people from a viewer hides their
      tabs too.
    * A host that wants this list narrower than its other reads writes a
      policy for that source.

  A row the viewer may not see cannot be acted on either. Every handler
  looks the id up in the same narrowed list, and answers an id outside it
  as a session that has ended.

  The tenant narrows the list on a `global?` actor resource too. A viewer
  whose scope has a tenant sees only that tenant's people, even where their
  read policies would show more, and sees everyone again when the tenant is
  cleared. On an actor resource with `multitenancy` that is not `global?`,
  a viewer whose scope has no tenant cannot read it, and sees no tabs. A
  read that fails for any reason lists nothing, and logs a warning with the
  error.

  The read runs on every presence diff, and every navigation of every tab
  is a diff. So each open copy of this page reads the actor resource once
  for each click anywhere in the cluster. It is one query by primary key,
  filtered to the people signed in.

  **What may they do on each row?** The host's `:impersonate` policy
  decides. It is checked for each row against the person the tab acts as.
  On an ordinary tab that is the person at it. On an impersonating tab it
  is the impersonated person. A row the viewer may not act on is still
  shown, with no control. Your own tabs are like this: no host policy lets
  somebody impersonate themselves.

  The page checks all three itself and does not depend on the route gate.
  A host may let users through its gate so that its layout can show them a
  notice, and a right lost after the page was opened only stops working on
  the next navigation.

  Every handler first checks whether the actor may impersonate anybody at
  all, before it reads the list. So an actor without the right never
  learns whether a session exists. A refused actor gets an error, not a
  flash, because the host may have replaced the layout that draws the
  flash.
  """

  use Phoenix.LiveView
  use Gettext, backend: AshQuick.Gettext

  import AshQuick.Components

  alias AshQuick.BrowserSessionPresence
  alias AshQuick.Config
  alias AshQuick.Impersonation
  alias AshQuick.LiveView.ActionErrors
  alias Phoenix.Socket.Broadcast

  require Logger

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: BrowserSessionPresence.subscribe()

    {:ok,
     socket
     |> assign(:page_title, gettext("Live Users"))
     |> assign(:search, "")
     |> assign(:impersonations_only, false)
     |> assign(:actors, %{})
     |> assign_sessions()}
  end

  @impl true
  def handle_info(%Broadcast{event: "presence_diff"}, socket) do
    {:noreply, assign_sessions(socket)}
  end

  # A host's auth hooks pass on unknown messages, so they are ignored here.
  def handle_info(_message, socket), do: {:noreply, socket}

  # One form, so a change to either input carries the other's value too.
  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> assign(:search, Map.get(params, "search", ""))
     |> assign(:impersonations_only, Map.get(params, "impersonations_only") == "true")
     |> assign_sessions()}
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    with_session(socket, id, fn session, socket ->
      authorize!(target_id(session), socket.assigns.scope, id)
      revoke(session, socket)
    end)
  end

  # Impersonates the person a tab belongs to. The token carries the page to land
  # on.
  def handle_event("impersonate", %{"id" => id}, socket) do
    with_session(socket, id, fn session, socket ->
      target = authorize!(target_id(session), socket.assigns.scope, id)
      impersonate(target, session, socket)
    end)
  end

  # Shared by every handler: first check the actor may impersonate anybody, then
  # look up the id. The per-record check is left to the handler.
  defp with_session(socket, id, fun) do
    authorize_actor!(socket.assigns.scope)

    case Enum.find(current_sessions(socket), &(&1.id == id)) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("That session has already ended."))
         |> assign_sessions()}

      session ->
        fun.(session, socket)
    end
  end

  defp revoke(%{id: id}, socket) do
    case BrowserSessionPresence.revoke(id) do
      :ok ->
        {:noreply, put_flash(socket, :info, gettext("Impersonation ended."))}

      # The tab went away between the lookup and the send.
      :error ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("That session has already ended."))
         |> assign_sessions()}
    end
  end

  defp impersonate(target, session, socket) do
    scope = socket.assigns.scope

    case Ash.update(target, %{}, action: Impersonation.action(), scope: scope) do
      {:ok, _target} ->
        token = Impersonation.Token.sign(AshQuick.Scope.real_actor(scope), target)

        # The destination goes with the token, so the tab arrives already
        # impersonating.
        {:noreply, push_event(socket, "impersonate", %{token: token, to: session.path || "/"})}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, ActionErrors.user_facing_message(error))}
    end
  end

  # Who the tab is acting as. Permissions are checked against this person.
  defp target_id(%{actor_id: nil, real_actor_id: real_actor_id}), do: real_actor_id
  defp target_id(%{actor_id: actor_id}), do: actor_id

  # The record is fetched without authorization and tenant on purpose. The
  # viewer can only reach rows it may read, so the only check left is the
  # `:impersonate` policy.
  defp authorize!(actor_id, scope, session_id) do
    case fetch_actor(actor_id, scope) do
      %{} = actor ->
        if may_impersonate?(actor, scope), do: actor, else: refuse!(scope, session_id)

      nil ->
        refuse!(scope, session_id)
    end
  end

  defp fetch_actor(nil, _scope), do: nil

  defp fetch_actor(actor_id, scope) do
    case Ash.get(Impersonation.resource!(), actor_id,
           scope: scope,
           authorize?: false,
           tenant: nil
         ) do
      {:ok, actor} -> actor
      {:error, _reason} -> nil
    end
  end

  defp may_impersonate?(actor, scope) do
    Ash.can?({actor, Impersonation.action()}, scope, tenant: nil)
  end

  # Whether this actor may impersonate anybody at all. Asked without a record: a
  # role check needs none, and a filter policy counts as yes in `Ash.can?/3`.
  # `authorize!/3` checks the target.
  defp authorize_actor!(scope) do
    if may_impersonate_anybody?(scope), do: :ok, else: refuse!(scope)
  end

  defp may_impersonate_anybody?(scope) do
    Ash.can?({Impersonation.resource!(), Impersonation.action()}, scope, tenant: nil)
  end

  defp refuse!(scope, session_id \\ nil) do
    raise AshQuick.Impersonation.NotAllowedError,
      session_id: session_id,
      actor: AshQuick.Scope.actor(scope)
  end

  # The register is shown only to an actor who could impersonate somebody, and
  # only for the people that actor may read.
  #
  # Presence diffs are frequent, so the list is narrowed once per render.
  defp assign_sessions(socket) do
    tracked = tracked(socket)
    socket = resolve_actors(socket, tracked)
    sessions = current_sessions(socket, tracked)

    socket
    |> assign(:sessions, sessions)
    |> assign(:groups, group(filter(sessions, socket.assigns)))
  end

  defp tracked(socket) do
    scope = socket.assigns.scope

    if may_impersonate_anybody?(scope),
      do: visible(BrowserSessionPresence.sessions(), Impersonation.resource!(), scope),
      else: []
  end

  @doc false
  # Public only for the library's tests.
  #
  # A tab is shown only when the viewer may read both people on it: the real
  # actor and the one being impersonated.
  def visible([], _resource, _scope), do: []

  def visible(sessions, resource, scope) do
    ids = Enum.flat_map(sessions, &[&1.real_actor_id, &1.actor_id])
    readable = readable_ids(ids, resource, scope)

    Enum.filter(sessions, fn session ->
      MapSet.member?(readable, session.real_actor_id) and
        MapSet.member?(readable, target_id(session))
    end)
  end

  # One read under the viewer's own scope and tenant, so the host's policies
  # decide. A failed read leaves the register empty.
  defp readable_ids(ids, resource, scope) do
    [key] = Ash.Resource.Info.primary_key(resource)
    ids = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()

    query =
      resource
      |> Ash.Query.do_filter([{key, [in: ids]}])
      |> Ash.Query.select([key])
      |> Ash.Query.set_context(%{action_source: AshQuick.browser_sessions_source()})

    case Ash.read(query, scope: scope, page: false) do
      {:ok, records} ->
        MapSet.new(records, &Map.fetch!(&1, key))

      # Logged, because an empty register otherwise looks like nobody is signed
      # in.
      {:error, error} ->
        Logger.warning("""
        the Live Users page could not read #{inspect(resource)} under the viewer's \
        scope, so it lists no tabs: #{Exception.message(Ash.Error.to_error_class(error))}
        """)

        MapSet.new()
    end
  end

  # Read fresh, not from the assign: a handler needs what is tracked now.
  defp current_sessions(socket), do: current_sessions(socket, tracked(socket))

  defp current_sessions(socket, tracked) do
    %{scope: scope, actors: actors} = socket.assigns

    Enum.map(tracked, &Map.put(&1, :openable?, allowed?(actors[target_id(&1)], scope)))
  end

  # A deleted target cannot be impersonated.
  defp allowed?(nil, _scope), do: false
  defp allowed?(actor, scope), do: may_impersonate?(actor, scope)

  # Actors are cached while the page is open, because every presence diff
  # re-renders. The permission is still checked on every render.
  defp resolve_actors(socket, sessions) do
    scope = socket.assigns.scope

    missing =
      sessions
      |> Enum.map(&target_id/1)
      |> Enum.reject(&(is_nil(&1) or Map.has_key?(socket.assigns.actors, &1)))
      |> Enum.uniq()

    assign(
      socket,
      :actors,
      Enum.into(missing, socket.assigns.actors, &{&1, fetch_actor(&1, scope)})
    )
  end

  defp filter(sessions, %{search: search, impersonations_only: impersonations_only}) do
    search = String.trim(search)

    Enum.filter(sessions, fn session ->
      (not impersonations_only or session.impersonating?) and matches?(session, search)
    end)
  end

  defp matches?(_session, ""), do: true

  # Searches both people on a tab, by label and by hint.
  defp matches?(session, search) do
    [session.real_actor_label, session.real_actor_hint, session.actor_label, session.actor_hint]
    |> Enum.reject(&is_nil/1)
    |> Enum.any?(&String.contains?(String.downcase(&1), String.downcase(search)))
  end

  # One group per real actor.
  defp group(sessions) do
    sessions
    |> Enum.group_by(& &1.real_actor_id)
    |> Enum.map(fn {real_actor_id, [first | _] = sessions} ->
      %{
        id: real_actor_id,
        label: first.real_actor_label,
        hint: first.real_actor_hint,
        sessions: Enum.sort_by(sessions, & &1.started_at, {:desc, DateTime})
      }
    end)
    |> Enum.sort_by(& &1.label)
  end

  # The detail page of an actor. Fixed, because the actor resource can be routed
  # at more than one path and nothing says which one to use.
  defp actor_path(actor_id), do: "/profile/#{actor_id}"

  @impl true
  def render(assigns) do
    ~H"""
    <section class="p-3 sm:p-5">
      <div class="mx-auto">
        <div class="card bg-base-100 shadow-md border border-base-300 rounded-2xl">
          <div class="card-body p-4 sm:p-6">
            <.header>
              <.icon name="hero-user-circle" class="w-6 h-6 inline-block me-2" /> {gettext(
                "Live Users"
              )}
              <:subtitle>
                {gettext(
                  "The people you may see who are signed in right now, the tabs they have open, and the page each one is on. A tab drops off this list when it is closed, signs out, or loses its connection."
                )}
              </:subtitle>
            </.header>

            <form
              id="browser-sessions-filter-form"
              phx-change="filter"
              class="mt-4 flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between"
            >
              <label for="session-search" class="sr-only">{gettext("Search by name")}</label>
              <label class="input input-sm w-full sm:max-w-xs">
                <.icon name="hero-magnifying-glass" class="w-4 h-4 opacity-50" />
                <input
                  type="text"
                  id="session-search"
                  name="search"
                  value={@search}
                  placeholder={gettext("Search by name")}
                  phx-debounce={120}
                  class="grow"
                />
              </label>

              <label class="flex items-center gap-2 text-sm cursor-pointer shrink-0">
                <%!-- An unchecked box sends no param, so the hidden one ahead of
                it is what makes "off" a value the server receives rather than an
                absence it has to guess at. --%>
                <input type="hidden" name="impersonations_only" value="false" />
                <input
                  type="checkbox"
                  name="impersonations_only"
                  value="true"
                  class="toggle toggle-sm"
                  checked={@impersonations_only}
                /> {gettext("Impersonations only")}
              </label>
            </form>

            <div :if={@groups == []} class="py-10 text-center text-base-content/60">
              <.icon name="hero-user-circle" class="w-10 h-10 mx-auto mb-2 opacity-40" />
              <p>{empty_message(@sessions, @search, @impersonations_only)}</p>
            </div>

            <div :if={@groups != []} id="browser-sessions" class="mt-4 flex flex-col gap-5">
              <div :for={group <- @groups} id={"person-#{group.id}"}>
                <div class="flex items-baseline gap-2 mb-2">
                  <.link
                    navigate={actor_path(group.id)}
                    class="link link-hover font-semibold truncate"
                  >
                    {group.label}
                  </.link>
                  <span :if={group.hint} class="text-sm text-base-content/60 truncate">
                    {group.hint}
                  </span>
                  <span class="text-xs text-base-content/50">
                    {tab_count(group.sessions)}
                  </span>
                </div>

                <!-- One card per tab rather than a row: each carries two people
                     plus a URL, which a table can only fit by scrolling
                     sideways on anything narrow. -->
                <div class="flex flex-col gap-3">
                  <div
                    :for={session <- group.sessions}
                    id={"session-#{session.id}"}
                    class="card bg-base-200 border border-base-300 rounded-xl"
                  >
                    <div class="card-body p-4 gap-4 lg:flex-row lg:items-center lg:justify-between">
                      <div class="flex flex-col gap-4 min-w-0 sm:flex-row sm:gap-8">
                        <.field label={gettext("Acting as")} class="min-w-0 sm:flex-1">
                          <div :if={session.impersonating?} class="flex flex-col gap-0 min-w-0">
                            <.link
                              navigate={actor_path(session.actor_id)}
                              class="link link-hover font-semibold truncate"
                            >
                              {session.actor_label}
                            </.link>
                            <span
                              :if={session.actor_hint}
                              class="text-sm text-base-content/60 truncate"
                            >
                              {session.actor_hint}
                            </span>
                            <span class="badge badge-warning badge-sm mt-1 w-fit">
                              {gettext("Impersonating")}
                            </span>
                          </div>
                          <p :if={not session.impersonating?} class="text-sm text-base-content/60">
                            {gettext("Themselves")}
                          </p>
                        </.field>

                        <.field label={gettext("Started")} class="min-w-0 sm:flex-1">
                          <p class="text-sm">
                            {Config.format_datetime(
                              session.started_at,
                              AshQuick.Scope.timezone(@scope)
                            )}
                          </p>
                          <p :if={session.ip} class="text-sm text-base-content/60">
                            {gettext("from %{ip}", ip: session.ip)}
                          </p>
                        </.field>

                        <.field label={gettext("Now viewing")} class="min-w-0 sm:flex-1">
                          <%!-- A new tab, because this page is a live picture of
                          something moving: following the link in place loses the
                          register you were watching it on. It goes with the
                          reader's own permissions, which the label says, because
                          a page that renders differently for them is exactly how
                          a support call ends in the wrong answer. --%>
                          <.link
                            :if={session.path}
                            href={session.path}
                            target="_blank"
                            class="link link-hover block text-sm font-mono truncate"
                            title={session.path}
                          >
                            {session.path}
                          </.link>
                          <p :if={is_nil(session.path)} class="text-sm text-base-content/40">
                            {gettext("Not on a page")}
                          </p>
                        </.field>
                      </div>

                      <div class="flex flex-col gap-2 lg:flex-row lg:items-center shrink-0">
                        <button
                          :if={session.openable? and session.path}
                          type="button"
                          class="btn btn-sm btn-primary"
                          phx-click="impersonate"
                          phx-value-id={session.id}
                        >
                          <.icon name="hero-eye" class="w-4 h-4" /> {gettext("Open as them")}
                        </button>

                        <.end_session_button
                          :if={session.impersonating? and session.openable?}
                          session_id={session.id}
                        />
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </section>
    """
  end

  defp tab_count(sessions) do
    count = length(sessions)
    ngettext("%{count} tab", "%{count} tabs", count, count: count)
  end

  # Three different reasons for an empty page.
  defp empty_message([], _search, _impersonations_only),
    do: gettext("Nobody is signed in right now.")

  defp empty_message(_sessions, _search, true),
    do: gettext("Nobody is impersonating anyone right now.")

  defp empty_message(_sessions, _search, _impersonations_only),
    do: gettext("Nobody matches that name.")

  # The card has no header row, so each value has its own label.
  attr(:label, :string, required: true)
  attr(:class, :string, default: nil)
  slot(:inner_block, required: true)

  defp field(assigns) do
    ~H"""
    <div class={@class}>
      <p class="text-xs uppercase tracking-wider text-base-content/40 mb-0.5">{@label}</p>
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr(:session_id, :string, required: true)
  attr(:class, :string, default: nil)

  defp end_session_button(assigns) do
    ~H"""
    <button
      type="button"
      class={["btn btn-sm btn-error", @class]}
      phx-click="revoke"
      phx-value-id={@session_id}
    >
      <.icon name="hero-x-mark" class="w-4 h-4" /> {gettext("End session")}
    </button>
    """
  end
end
