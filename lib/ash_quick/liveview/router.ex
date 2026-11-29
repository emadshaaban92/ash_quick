defmodule AshQuick.LiveView.Router do
  @moduledoc """
  Declares the routes a QuickView serves.

  A QuickView serves up to four paths under one base path. So the router
  gives the base path once:

      import AshQuick.LiveView.Router

      quick_view "/products", MyAppWeb.ProductLive.Quick

  This expands to:

      live "/products",             MyAppWeb.ProductLive.Quick, nil
      live "/products/create",      MyAppWeb.ProductLive.Quick, :create
      live "/products/:id",         MyAppWeb.ProductLive.Quick, nil
      live "/products/:id/:action", MyAppWeb.ProductLive.Quick, nil

  ## Choosing which routes to serve

  `:only` and `:except` choose from the four routes above: `:index`,
  `:create`, `:show` and `:action`. They do not name resource actions. One
  `/:id/:action` route serves every action of the resource, so the router
  does not change when an action is added.

      quick_view "/audit_logs", MyAppWeb.AuditLogLive.Quick, only: [:index, :show]
      quick_view "/items", MyAppWeb.ItemLive.Quick, except: [:create]

  Leave out `:create` for a resource that only the system creates, such as
  an audit log. The list page reads the routes with `served_shapes/2`, and
  draws no New button for a base path with no `/create` route, whatever the
  create policy says. Passing both `:only` and `:except` is an error.

  A query string cannot get around them. `?action=` names another list or
  another create on the URLs without an id, as in
  `/products?action=newest_first` or `/products/create?action=quick_add`.
  The page it names needs its own route: a create needs `:create`, and a
  list needs `:index`. Otherwise the URL is not found. The id, and the
  action under an id, are read from the path only. So `?id=` and
  `/products/1?action=update` have no effect.

  ## Always route a QuickView with this macro

  Each generated route has its base path in its route metadata, and the
  QuickView reads it from there on a request. So the path is written once,
  in the router, and cannot differ from the module. A QuickView reached
  through a hand-written `live/3` has no base path, and raises an error. It
  does not draw a page with broken links.

  The metadata holds the path the route is served at. So a `quick_view`
  inside `scope "/admin"` serves `/admin/products`, and builds its links
  from `/admin/products` too.
  """

  # The order is the match order: `/create` must come before `/:id`.
  @shapes [
    index: {"", nil},
    create: {"/create", :create},
    show: {"/:id", nil},
    action: {"/:id/:action", nil}
  ]

  @names Keyword.keys(@shapes)

  @doc """
  Routes `path` to `live_view`, a module using `AshQuick.LiveView.QuickView`.

  Accepts `:only` or `:except`, taking a subset of
  `#{inspect(Keyword.keys(@shapes))}`. See the module documentation.
  """
  defmacro quick_view(path, live_view, opts \\ [])

  defmacro quick_view(path, live_view, opts) when is_binary(path) and is_list(opts) do
    routes =
      for {shape, route, live_action} <- shaped_routes(path, opts) do
        quote do
          Phoenix.LiveView.Router.live(
            unquote(route),
            unquote(live_view),
            unquote(live_action),
            metadata: %{
              ash_quick: %{
                # The path with the `scope` prefix. The page builds its links
                # from it.
                base_path: Phoenix.Router.scoped_path(__MODULE__, unquote(path)),
                # The route's shape. Path and query params arrive merged, so
                # only the route knows whether an `id` or `action` came from the
                # path.
                shape: unquote(shape)
              }
            }
          )
        end
      end

    quote do
      require Phoenix.LiveView.Router
      (unquote_splicing(routes))
    end
  end

  defmacro quick_view(path, _live_view, opts) do
    raise ArgumentError, """
    quick_view/3 expects a literal path and a literal option list, so that the
    routes it declares can be built at compile time.

    Got path: #{Macro.to_string(path)}
        opts: #{Macro.to_string(opts)}
    """
  end

  @doc """
  Which of the four routes `router` serves for `base_path`.

  A QuickView draws controls that lead to routes, and `:only` or `:except`
  may have left some routes out. The New button matters most, because only
  the create policy decides whether it shows. So the page asks which routes
  exist, and does not assume all four.

  The literal route paths are matched. `Phoenix.Router.route_info/4` is not
  used, because it would match `<base>/create` against the `/:id` route,
  and report a create route that does not exist.
  """
  @spec served_shapes(module(), String.t()) :: MapSet.t(atom())
  def served_shapes(router, base_path) do
    paths = MapSet.new(Phoenix.Router.routes(router), & &1.path)

    for {name, {suffix, _live_action}} <- @shapes,
        MapSet.member?(paths, base_path <> suffix),
        into: MapSet.new(),
        do: name
  end

  @doc false
  def __routes__(path, opts) do
    for {_shape, route, live_action} <- shaped_routes(path, opts), do: {route, live_action}
  end

  defp shaped_routes(path, opts) do
    selected = selected_shapes(opts)

    for {name, {suffix, live_action}} <- @shapes,
        name in selected,
        do: {name, path <> suffix, live_action}
  end

  defp selected_shapes(opts) do
    case {Keyword.get(opts, :only), Keyword.get(opts, :except)} do
      {nil, nil} ->
        @names

      {only, nil} ->
        validate!(only, :only)

      {nil, except} ->
        validate!(except, :except)
        reject_empty!(@names -- except, except)

      {_only, _except} ->
        raise ArgumentError,
              "quick_view/3 accepts :only or :except, not both"
    end
  end

  defp validate!(shapes, key) when is_list(shapes) and shapes != [] do
    case Enum.reject(shapes, &(&1 in @names)) do
      [] -> shapes
      unknown -> raise ArgumentError, invalid_message(key, unknown)
    end
  end

  defp validate!(shapes, key), do: raise(ArgumentError, invalid_message(key, shapes))

  defp reject_empty!([], except) do
    raise ArgumentError, """
    quick_view/3 :except of #{inspect(except)} leaves no routes at all. A
    QuickView that serves nothing should not be routed.
    """
  end

  defp reject_empty!(shapes, _except), do: shapes

  defp invalid_message(key, got) do
    """
    quick_view/3 :#{key} expects a non-empty list drawn from #{inspect(@names)}.

    Got: #{inspect(got)}

    These name route shapes, not resource actions — `/:id/:action` already
    serves every action the resource has.
    """
  end
end
