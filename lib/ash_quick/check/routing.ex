defmodule AshQuick.Check.Routing do
  @moduledoc false
  # Checks the router against what a QuickView reads from it at request time.
  #
  # `quick_view/3` validates its own routes at compile time. It cannot see a
  # QuickView routed with a plain `live/3`, a route wrongly labelled as a
  # QuickView's, or a route set that leaves out an action that still has a
  # button.

  alias AshQuick.Check.Finding

  def run(router, gates \\ [])

  def run(nil, _gates), do: {[], [{:routing, "no router was given, so no route was read"}]}

  def run(router, gates) do
    all = Phoenix.Router.routes(router)
    served = MapSet.new(all, & &1.path)
    live_routes = Enum.filter(all, &(&1.plug == Phoenix.LiveView.Plug))

    findings =
      hand_routed(router, live_routes) ++
        mislabelled(router, live_routes) ++
        stray_base_paths(live_routes) ++
        route_gaps(live_routes, served) ++
        ungated(live_routes, Enum.map(gates, &hook_id/1))

    {findings, []}
  end

  defp hand_routed(router, routes) do
    for route <- routes,
        quick_view?(route),
        not match?(%{ash_quick: %{base_path: _}}, route.metadata) do
      %Finding{
        check: :hand_routed_quick_view,
        subject: route.path,
        message: """
        #{route.path} leads to #{inspect(view(route))}, a QuickView, but was \
        declared with a plain `live/3`.

        A QuickView reads the path it builds every link from off its route's \
        metadata, and only `quick_view/3` writes it. So this page does not \
        render with broken links — it raises the first time it is asked for one.

            import AshQuick.LiveView.Router

            quick_view "#{base_guess(route.path)}", #{inspect(view(route))}

        in #{inspect(router)}.
        """
      }
    end
  end

  defp mislabelled(router, routes) do
    for route <- routes, Map.has_key?(route.metadata, :ash_quick), not quick_view?(route) do
      %Finding{
        check: :mislabelled_route,
        subject: route.path,
        message: """
        #{route.path} carries `ash_quick` route metadata, but \
        #{inspect(view(route))} is not a QuickView.

        The metadata is what `AshQuick.Nav.Info` discovers a page by, so this \
        route puts an entry in the sidebar and a tile in the apps grid for a \
        view that knows nothing about either — and tries to read a resource off \
        it to label them with. Drop the metadata in #{inspect(router)}, or \
        point the route at the QuickView it was meant for.
        """
      }
    end
  end

  # A `quick_view` inside a `scope` must carry the prefixed path.
  defp stray_base_paths(routes) do
    for route <- routes,
        quick_view?(route),
        %{ash_quick: %{base_path: base}} <- [route.metadata],
        not under?(route.path, base) do
      %Finding{
        check: :stray_base_path,
        subject: route.path,
        message: """
        #{route.path} is served outside the base path it carries, #{base}.

        #{inspect(view(route))} builds every link it renders from #{base}, so \
        each one leads out of the part of the router this route actually lives \
        in.
        """
      }
    end
  end

  # `:only` and `:except` can leave out a route that a control still links to.
  #
  # The New button is hidden by `ListView` when the `:create` route is not
  # served. These two cannot be hidden safely, so they are reported:
  #
  #   * the "View details" link: a create redirects to `<base>/<id>` too;
  #   * `/:id/:action` serves every action, so leaving it out says nothing
  #     about any one action.
  #
  # A base path with no resource is skipped. It is already reported as
  # `:mislabelled_route`.
  defp route_gaps(routes, served) do
    routes
    |> quick_views()
    |> Enum.flat_map(fn
      {_base, nil} ->
        []

      {base, resource} ->
        missing_show(base, resource, served) ++ missing_actions(base, resource, served)
    end)
  end

  # Without a list there are no rows and no link.
  defp missing_show(base, resource, served) do
    if MapSet.member?(served, base) and not MapSet.member?(served, base <> "/:id") do
      [
        %Finding{
          check: :unroutable_show,
          subject: base <> "/:id",
          message: """
          #{base} lists #{inspect(resource)} and serves no `/:id` route.

          Every row renders a "View details" link to #{base}/<id>, and a \
          successful create redirects there. Both are 404s.

              quick_view "#{base}", TheLive.Quick, only: [:index, :show]
          """
        }
      ]
    else
      []
    end
  end

  defp missing_actions(base, resource, served) do
    if MapSet.member?(served, base <> "/:id/:action") do
      []
    else
      Enum.map(record_actions(resource), &unroutable_action(base, resource, &1))
    end
  end

  defp unroutable_action(base, resource, action) do
    %Finding{
      check: :unroutable_action,
      subject: "#{base}/:id/#{action.name}",
      message: """
      #{inspect(resource)}'s #{inspect(action.name)} is offered on #{base}'s \
      records, and #{base} serves no `/:id/:action` route.

      Every update and destroy, with inputs or without, opens in the action \
      modal at #{base}/:id/#{action.name}: a form when it takes inputs, a \
      confirmation when it takes none. The button renders as soon as the \
      action's policies allow it — a policy that denies it today is all that is \
      standing between this and a 404.

      Either widen the route set:

          quick_view "#{base}", TheLive.Quick

      or, if this action is genuinely not meant to be taken from the UI, make \
      it `public? false`: a private action is offered on no page. A policy \
      that forbids it hides the button today, but this check does not read \
      policies, so the action is still reported.
      """
    }
  end

  # One finding per page. A hook the view declares with `on_mount` counts like
  # one the session runs. A bare module means its `:default` stage.
  defp hook_id({module, _arg} = id) when is_atom(module), do: id
  defp hook_id(module) when is_atom(module), do: {module, :default}

  defp ungated(routes, gates) do
    routes
    |> Enum.filter(&(match?(%{ash_quick: %{base_path: _}}, &1.metadata) and quick_view?(&1)))
    |> Enum.group_by(& &1.metadata.ash_quick.base_path)
    |> Enum.sort()
    |> Enum.flat_map(fn {base, routes} ->
      case Enum.reject(routes, &gated?(&1, gates)) do
        [] -> []
        [route | _] -> [ungated_quick_view(base, route)]
      end
    end)
  end

  defp ungated_quick_view(base, route) do
    %Finding{
      check: :ungated_quick_view,
      subject: base,
      message: """
      #{base} serves #{inspect(view(route))} #{where(route)}, which does not \
      run `AshQuick.LiveView.RouteGate`.

      The nav hides #{base} from a scope its access control does not grant, \
      and nothing refuses that scope the page when it types the URL. Add the \
      gate after the stages that assign the scope and require a user:

          live_session :authenticated,
            on_mount: [
              AshQuick.LiveView.Mount,
              {MyAppWeb.UserAuth, :assign_scope},
              {MyAppWeb.UserAuth, :require_user},
              AshQuick.LiveView.RouteGate
            ] do

      A gate of your own that refuses the same paths is named instead, as \
      `config :ash_quick, check: [gates: [{MyAppWeb.UserAuth, :require_user}]]`.
      """
    }
  end

  # A route outside every `live_session` is in Phoenix's `:default` one, which
  # cannot have an `on_mount`.
  defp where(%{metadata: %{phoenix_live_view: {_view, _action, _opts, %{name: :default}}}}),
    do: "outside any live session"

  defp where(%{metadata: %{phoenix_live_view: {_view, _action, _opts, %{name: name}}}}),
    do: "in the live session #{inspect(name)}"

  defp gated?(route, gates),
    do: Enum.any?(session_hooks(route) ++ view_hooks(route), &gate_hook?(&1, gates))

  defp gate_hook?(%{id: {AshQuick.LiveView.RouteGate, _arg}}, _gates), do: true
  defp gate_hook?(%{id: id}, gates), do: id in gates

  defp session_hooks(%{metadata: %{phoenix_live_view: {_view, _action, _opts, session}}}),
    do: get_in(session, [:extra, :on_mount]) || []

  defp view_hooks(route) do
    view = view(route)

    if Code.ensure_loaded?(view) and function_exported?(view, :__live__, 0) do
      case view.__live__() do
        %{lifecycle: %{mount: hooks}} -> hooks
        _live -> []
      end
    else
      []
    end
  end

  # The actions the page offers on a record.
  defp record_actions(nil), do: []
  defp record_actions(resource), do: AshQuick.LiveView.Utils.record_actions(resource)

  @doc false
  # Every QuickView the router serves, as `{base_path, resource}`.
  def quick_views(routes) do
    routes
    |> Enum.flat_map(fn route ->
      case route.metadata do
        %{ash_quick: %{base_path: base}} -> [{base, resource(route)}]
        _metadata -> []
      end
    end)
    |> Enum.uniq_by(&elem(&1, 0))
  end

  defp under?(path, base), do: path == base or String.starts_with?(path, base <> "/")

  # Guesses the base path of a hand-written route: everything before the first
  # dynamic segment, so `/scan/:id` gives `/scan`.
  defp base_guess(path) do
    path
    |> String.split("/")
    |> Enum.take_while(&(not String.starts_with?(&1, ":")))
    |> Enum.join("/")
    |> case do
      "" -> path
      guess -> guess
    end
  end

  defp resource(route) do
    view = view(route)

    if Code.ensure_loaded?(view) and function_exported?(view, :__ash_quick_options__, 0) do
      view.__ash_quick_options__().resource
    end
  end

  # `function_exported?/3` returns false for a module that is not loaded yet.
  defp quick_view?(route) do
    view = view(route)
    Code.ensure_loaded?(view) and function_exported?(view, :__ash_quick_options__, 0)
  end

  defp view(route), do: elem(route.metadata.phoenix_live_view, 0)
end
