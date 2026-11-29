defmodule AshQuick.Nav.Info do
  @moduledoc """
  Resolves a declared nav against the routes a router serves, and filters
  the result to what a scope may open.

  The sidebar and the grid both draw `sections/1`. The other functions are
  public so a test can check the same nav against the router and the host's
  access control.
  """

  alias AshQuick.Config
  alias AshQuick.Labels
  alias AshQuick.LiveView.Utils
  alias AshQuick.Nav.Entry
  alias AshQuick.Nav.Group
  alias AshQuick.Nav.Section

  @default_icon "hero-rectangle-stack-solid"

  @doc """
  The nav that `scope` may open, in the order it was declared, with labels
  in the reader's language (`AshQuick.Labels.translate/1`).

  Groups come in the order they were declared. Each holds only the entries
  the scope may open, and a group with none is dropped. Entries in no group
  come first, in one section with no group. The sidebar draws that section
  without a heading, and the grid skips it.
  """
  def sections(scope), do: sections(scope, Config.nav())

  def sections(scope, nav), do: sections(scope, nav, router(nav))

  def sections(scope, nav, router) do
    allowed = allowed_routes(scope, nav)

    # Resolving labels costs, so entries the scope cannot reach are dropped
    # first.
    entries =
      nav
      |> unresolved(router)
      |> Enum.filter(fn {entry, _resource} -> allowed?(entry.path, allowed) end)
      |> Enum.map(fn {entry, resource} -> resolve(entry, resource) end)
      |> Enum.map(&%{&1 | label: Labels.translate(&1.label)})

    by_path = Map.new(entries, &{&1.path, &1})
    groups = groups(nav)
    grouped = MapSet.new(Enum.flat_map(groups, & &1.paths))

    ungrouped_section(Enum.reject(entries, &MapSet.member?(grouped, &1.path))) ++
      group_sections(groups, by_path)
  end

  @doc """
  Every entry, whether a scope may open it or not: the declared ones first,
  then the QuickViews the router serves that the nav does not declare.

  Each has a label and an icon, even when the declaration gave none.
  """
  def entries(nav, router) do
    nav
    |> unresolved(router)
    |> Enum.map(fn {entry, resource} -> resolve(entry, resource) end)
  end

  @doc "The router `nav` declared its QuickViews are discovered from, or `nil`."
  def router(nav), do: persisted(nav, :router)

  @doc "The `AshQuick.AccessControl` `nav` declared it is filtered through, or `nil`."
  def access_control(nav), do: persisted(nav, :access_control)

  @doc "The groups the nav declares, in declaration order."
  def groups(nav), do: nav |> entities() |> Enum.filter(&is_struct(&1, Group))

  @doc "The entries the nav declares, before their labels and icons are resolved."
  def declared_entries(nav), do: nav |> entities() |> Enum.filter(&is_struct(&1, Entry))

  @doc """
  The base path of every QuickView `router` serves, paired with its resource.

  It is read from the route metadata that
  `AshQuick.LiveView.Router.quick_view/3` writes. So the routes of one
  QuickView give one base path, with no path parsing, and a path the router
  does not serve cannot appear.
  """
  def discovered(nil), do: []

  def discovered(router) do
    router
    |> Phoenix.Router.routes()
    |> Enum.flat_map(fn
      %{metadata: %{ash_quick: %{base_path: path}}} = route -> [{path, resource(route)}]
      _route -> []
    end)
    |> Enum.uniq_by(&elem(&1, 0))
  end

  @doc """
  Whether `routes` covers `path`: the path is equal to a route, or under
  one.

  The nav uses this rule everywhere, and `AshQuick.LiveView.RouteGate`
  uses it on navigation. A scope granted `/products` may open an entry for
  `/products`, and a scope granted `/scan` may open `/scan/history`.

  The path and every route are matched as the router reads them, with
  empty segments dropped. So `//users` and `/users/` are `/users`. If they
  were matched as written, a grant of `/` would cover `//users`, which
  Phoenix serves as `/users`. A `nil` path is `/`.

      iex> AshQuick.Nav.Info.allowed?("/products/123", ["/products"])
      true

      iex> AshQuick.Nav.Info.allowed?("/products_archive", ["/products"])
      false
  """
  def allowed?(_path, :all), do: true

  def allowed?(path, routes) when is_list(routes) do
    path = normalize_path(path)

    Enum.any?(routes, fn route ->
      route = normalize_path(route)
      # A `/` grant is `/` alone: no normalised path starts with `//`.
      path == route or String.starts_with?(path, route <> "/")
    end)
  end

  @doc false
  # A path as the router reads it: empty segments dropped, `nil` as `/`.
  def normalize_path(nil), do: "/"

  def normalize_path(path) when is_binary(path),
    do: "/" <> Enum.join(String.split(path, "/", trim: true), "/")

  @doc """
  The routes `scope` may open, or `:all` when `nav` declares no access
  control.
  """
  def allowed_routes(scope, nav) do
    case access_control(nav) do
      nil -> :all
      module -> module.routes_for(scope)
    end
  end

  @doc """
  The path of the details page of `record` for `scope`, or `nil` when
  there is none the scope may open.

  The base path is the one the record's resource declares under `display`,
  when the router serves it as a QuickView over that resource with a
  details route. Otherwise it is the one `details_base_paths/2` finds, but
  only when it finds exactly one: a resource served by two pages has not
  said which is its own.

  The access control is asked about the record's own path. So a scope
  granted only some of a resource's pages gets links to only those.

  A page that links several records should build one `details_linker/3`.
  """
  def details_path(record, scope), do: details_path(record, scope, Config.nav())

  def details_path(%resource{} = record, scope, nav),
    do: details_linker([resource], scope, nav).(record)

  def details_path(_record, _scope, _nav), do: nil

  @doc """
  A function that returns what `details_path/3` returns for `scope`, for
  records of `resources`. A page builds it once for each render, and calls
  it for each record it links. A record of any other resource has no path.

  Each resource's base path is resolved once, when the function is built.
  The access control is asked once, and not at all when none of
  `resources` has a details page.
  """
  def details_linker(resources, scope, nav \\ Config.nav()) do
    router = router(nav)

    bases =
      resources
      |> Enum.uniq()
      |> Enum.map(&{&1, base_path(&1, router)})
      |> Enum.reject(fn {_resource, base} -> is_nil(base) end)
      |> Map.new()

    allowed = if map_size(bases) == 0, do: [], else: allowed_routes(scope, nav)

    &record_details_path(&1, bases, allowed)
  end

  defp record_details_path(%resource{id: id}, bases, allowed) when not is_nil(id) do
    with base when is_binary(base) <- Map.get(bases, resource),
         path = base <> "/" <> URI.encode(to_string(id), &URI.char_unreserved?/1),
         true <- allowed?(path, allowed) do
      path
    else
      _ -> nil
    end
  end

  defp record_details_path(_record, _bases, _allowed), do: nil

  @doc """
  The base path of the details pages of `resource`, or `nil`. It is the
  resource's declared `display` path when that is one of
  `details_base_paths/2`, or else the only one `details_base_paths/2`
  finds.

  A declared path that the router does not serve this way gives `nil`, not
  a link to a missing page. `mix ash_quick.check` reports it.
  """
  def base_path(resource, router) do
    paths = details_base_paths(resource, router)

    case {AshQuick.Info.display_path(resource), paths} do
      {nil, [path]} -> path
      {nil, _none_or_several} -> nil
      {declared, paths} -> if declared in paths, do: declared
    end
  end

  @doc """
  The base path of every QuickView that `router` serves over `resource`
  with a details route (`<path>/:id` is a route of that QuickView).

  A base path with a dynamic segment (a QuickView inside
  `scope "/orgs/:org_id"`) is left out, because its value is not known
  here.
  """
  def details_base_paths(resource, router) do
    for {path, ^resource} <- details_pages(router), do: path
  end

  # Cached per compiled router.
  defp details_pages(nil), do: []

  defp details_pages(router) do
    key = {__MODULE__, :details_pages, router}
    md5 = router.module_info(:md5)

    case :persistent_term.get(key, nil) do
      {^md5, pages} ->
        pages

      _missing_or_stale ->
        pages =
          for {path, resource} <- discovered(router),
              resource != nil,
              not String.contains?(path, [":", "*"]),
              serves_details?(router, path, resource),
              do: {path, resource}

        :persistent_term.put(key, {md5, pages})
        pages
    end
  end

  # One match against the router. Any id other than "create" reaches the details
  # route. It must be this QuickView's route, not a hand-written page at the
  # same path.
  defp serves_details?(router, base, resource) do
    case Phoenix.Router.route_info(router, "GET", base <> "/0", nil) do
      %{route: route, ash_quick: %{base_path: ^base}, phoenix_live_view: {view, _, _, _}} ->
        route == base <> "/:id" and view_resource(view) == resource

      _ ->
        false
    end
  end

  defp entities(nil), do: []
  defp entities(nav), do: Spark.Dsl.Extension.get_entities(nav, [:nav])

  defp persisted(nil, _key), do: nil
  defp persisted(nav, key), do: Spark.Dsl.Extension.get_persisted(nav, key)

  defp ungrouped_section([]), do: []
  defp ungrouped_section(entries), do: [%Section{group: nil, entries: entries}]

  defp group_sections(groups, by_path) do
    groups
    |> Enum.map(
      &%Section{
        group: %{&1 | label: Labels.translate(&1.label)},
        entries: Enum.flat_map(&1.paths, fn path -> List.wrap(by_path[path]) end)
      }
    )
    |> Enum.reject(&(&1.entries == []))
  end

  # Every entry with the resource its label can come from, in render order:
  # declared first, then the QuickViews nothing declared.
  defp unresolved(nav, router) do
    discovered = discovered(router)
    resources = Map.new(discovered)
    declared = declared_entries(nav)
    declared_paths = MapSet.new(declared, & &1.path)

    Enum.map(declared, &{&1, Map.get(resources, &1.path)}) ++
      for {path, resource} <- discovered,
          not MapSet.member?(declared_paths, path),
          do: {%Entry{path: path}, resource}
  end

  defp resolve(%Entry{} = entry, resource) do
    %{
      entry
      | resource: resource,
        label: entry.label || derived_label(entry.path, resource),
        icon: entry.icon || @default_icon
    }
  end

  # The resource's plural name is used only when the path's last segment matches
  # the resource. A path that serves it under another name keeps its own label.
  defp derived_label(path, nil), do: path_label(path)

  defp derived_label(path, resource) do
    case Ash.Resource.Info.plural_name(resource) do
      nil -> path_label(path)
      plural -> Utils.humanize(plural)
    end
  end

  defp path_label(path) do
    case String.split(path, "/", trim: true) do
      [] -> path
      segments -> segments |> List.last() |> Utils.humanize()
    end
  end

  # A route added with a plain `live/3` has no options, and the module may not
  # be loaded yet.
  defp resource(route), do: route.metadata.phoenix_live_view |> elem(0) |> view_resource()

  defp view_resource(view) do
    if Code.ensure_loaded?(view) and function_exported?(view, :__ash_quick_options__, 0) do
      view.__ash_quick_options__().resource
    end
  end
end
