defmodule AshQuick.LiveView.RouteGate do
  @moduledoc """
  Refuses a navigation to a route the scope was not granted.

  `AshQuick.AccessControl` says which routes a scope may open, and the nav
  draws only those. Without this stage, a route that no role was granted
  still serves its page to anyone who types the URL. Resource policies
  still decide which records that page shows, so such a route shows pages,
  not rows. But it does show them.

  Put it in the `on_mount` of every live session that serves QuickViews.
  It goes after the stage that assigns `@scope`, and after the stage that
  sends a signed-out visitor to the sign-in page:

      live_session :authenticated,
        on_mount: [
          AshQuick.LiveView.Mount,
          {MyAppWeb.UserAuth, :assign_scope},
          {MyAppWeb.UserAuth, :require_user},
          AshQuick.LiveView.RouteGate
        ] do
        quick_view "/products", MyAppWeb.ProductLive.Quick
      end

  Placed before the sign-in check, it would answer a signed-out visitor
  with a 403, not with the sign-in page. `mix ash_quick.check` reports a
  QuickView routed in a live session without the gate as
  `:ungated_quick_view`.

  ## What it checks

  It asks the access control that the configured nav names
  (`config :ash_quick, nav:`), or the one given as `access_control:`. It
  calls `routes_for/1` with `socket.assigns.scope`, and matches the path as
  the nav does (`AshQuick.Nav.Info.allowed?/2`): `/products` covers
  `/products` and `/products/123`, but not `/products_archive`. So the
  sidebar and the gate always agree about a path.

  It checks on every `handle_params`, not only on mount. So a live patch,
  or a navigation inside the live session, is refused like a fresh load.

  Only the path is matched. The query string, where a QuickView keeps its
  filters and its open action, is not. The path is matched as the router
  reads it, with empty segments dropped, so `//users` is refused exactly as
  `/users` is.

  With no access control to ask, it raises when the page mounts. A gate
  that let the page through because it had no list would leave every route
  open.

  A scope gets exactly the routes `routes_for/1` returns. Some hosts have
  their own gate that lets certain scopes reach any page, so that the
  layout can show them a notice. Such a host either grants those scopes
  their routes in the access control, or keeps its own gate and names it to
  `mix ash_quick.check` as `check: [gates: [...]]` (see `AshQuick.Check`).

  ## A refusal

  The gate raises `AshQuick.LiveView.RouteGate.NotAllowedError`, and Plug
  answers it with a 403. Each refusal also emits
  `[:ash_quick, :route_gate, :refused]` (see `AshQuick.Telemetry`), which a
  host can count or alert on.

  A tab that impersonates (`AshQuick.LiveView.Mount.actor/1`) is sent to
  the fallback path with a flash. Its first render ran as the real actor,
  who may have the route. So an error would fail only the connected mount,
  the client would reload the same page, and it would fail again.

  The fallback is `"/"` unless `fallback:` names another path. It should be
  a route every role has: a tab refused at the fallback itself gets the
  error. The fallback is compared by its path, as the router reads it, so
  a query string or a trailing slash on it makes no difference.

  ## Options

  Pass them as the hook's argument, `{AshQuick.LiveView.RouteGate, opts}`:

    * `:access_control` — the `AshQuick.AccessControl` to ask. Defaults to
      the one the configured nav declares.
    * `:fallback` — where a refused impersonating tab is sent. Defaults to
      `"/"`.

  ## Views that are not gated

  A LiveView that is not the root of a routed page has no path of its own,
  and is not gated. This is a view rendered from a controller, or one
  rendered with `live_render/3` inside another LiveView (sticky or not),
  whose page was gated. So a view that declares the gate with `on_mount`
  can also be rendered nested.
  """

  use Gettext, backend: AshQuick.Gettext

  alias AshQuick.Config
  alias AshQuick.LiveView.Mount
  alias AshQuick.Nav.Info
  alias Phoenix.LiveView

  defmodule NotAllowedError do
    @moduledoc """
    Raised when a scope opens a route its access control does not grant.

    It has `plug_status: 403`, so Plug answers it as Forbidden. `:path` is
    the refused path, and `:actor` is the scope's actor, if it has one.
    """
    defexception [:path, :actor, plug_status: 403]

    @impl true
    def message(%{path: path}), do: "not allowed to access #{path}"
  end

  @hook :ash_quick_route_gate

  @doc false
  def on_mount(:default, params, session, socket), do: on_mount([], params, session, socket)

  def on_mount(opts, _params, _session, socket) when is_list(opts) do
    access_control = access_control!(opts)
    fallback = Keyword.get(opts, :fallback, "/")

    if root_at_router?(socket) do
      {:cont,
       LiveView.attach_hook(socket, @hook, :handle_params, fn _params, uri, socket ->
         gate(socket, URI.parse(uri).path, access_control, fallback)
       end)}
    else
      {:cont, socket}
    end
  end

  # Only the root LiveView of a routed page has a path. A nested `live_render`
  # child has a parent pid, a sticky one has `sticky?`, and one rendered from a
  # controller has no router.
  defp root_at_router?(%{router: nil}), do: false
  defp root_at_router?(%{parent_pid: parent}) when is_pid(parent), do: false
  defp root_at_router?(%{sticky?: true}), do: false
  defp root_at_router?(_socket), do: true

  @doc """
  True when `access_control` lets `scope` open `path`.

  This is the check the gate runs on every navigation. Use it in a
  controller or a test that needs the same answer. The path is matched with
  empty segments dropped, as the router reads it
  (`AshQuick.Nav.Info.allowed?/2`).
  """
  def allowed?(access_control, scope, path)
      when is_atom(access_control) and (is_binary(path) or is_nil(path)) do
    Info.allowed?(path, access_control.routes_for(scope))
  end

  defp gate(socket, path, access_control, fallback) do
    scope = socket.assigns[:scope]

    cond do
      allowed?(access_control, scope, path) ->
        {:cont, socket}

      Mount.actor(socket) != nil and not same_path?(path, fallback) ->
        refused(socket, path, :redirected)

        {:halt,
         socket
         |> LiveView.put_flash(
           :error,
           gettext("The person you are acting as can't open %{path}.", path: path)
         )
         |> LiveView.push_navigate(to: fallback)}

      true ->
        refused(socket, path, :forbidden)
        raise NotAllowedError, path: path, actor: AshQuick.Scope.actor(scope)
    end
  end

  # Counted as `[:ash_quick, :route_gate, :refused]`.
  defp refused(socket, path, outcome) do
    scope = socket.assigns[:scope]

    AshQuick.Telemetry.event([:route_gate, :refused], %{
      path: path,
      quick_view: socket.view,
      scope: scope,
      actor: AshQuick.Scope.actor(scope),
      outcome: outcome
    })
  end

  # Compared as normalized paths, so `fallback: "/dash?tab=1"` or `"/dash/"`
  # counts as the page `/dash`.
  defp same_path?(path, fallback),
    do: Info.normalize_path(path) == Info.normalize_path(URI.parse(fallback).path)

  defp access_control!(opts) do
    case Keyword.get_lazy(opts, :access_control, fn -> Info.access_control(Config.nav()) end) do
      nil ->
        raise ArgumentError, """
        #{inspect(__MODULE__)} has no access control to ask.

        Name one on the nav, `use AshQuick.Nav, access_control: MyAppWeb.AccessControl`, \
        with the nav set as `config :ash_quick, nav: MyAppWeb.Nav`, or pass it to the \
        stage: `{#{inspect(__MODULE__)}, access_control: MyAppWeb.AccessControl}`.
        """

      module ->
        module
    end
  end
end
