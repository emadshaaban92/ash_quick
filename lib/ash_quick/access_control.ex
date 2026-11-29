defmodule AshQuick.AccessControl do
  @moduledoc """
  The behaviour that says which routes a scope may open.

  AshQuick knows nothing about an app's roles or routing rules. The host
  implements this behaviour and names the module on its nav:

      defmodule MyAppWeb.Nav do
        use AshQuick.Nav,
          router: MyAppWeb.Router,
          access_control: MyAppWeb.AccessControl
      end

  AshQuick asks it in two places:

    * The sidebar and the apps grid list only the paths the scope may
      open.
    * `AshQuick.LiveView.RouteGate`, in the live session's `on_mount`,
      refuses a navigation to any other path.

  Without the gate, the list hides links and refuses nothing. A nav that
  names no access control lists every entry, and the gate refuses to mount
  without one.

  ## Why a behaviour and not `Ash.can?`

  `Ash.can?({resource, :read}, scope)` cannot decide what the sidebar
  shows. A filter policy does not refuse an action. It adds a filter to the
  query and lets it run, so `Ash.can?` returns `true`, and only the query
  shows whether any rows come back. A sidebar built on it would show
  resources the user has no access to. Which pages a user may open is a
  separate question from which rows they may read, and the host app
  answers it.
  """

  @doc """
  Returns the route paths the scope may open. Each is a string that starts
  with a slash, such as `"/products"`.

  A route covers itself and every path under it: `"/products"` covers
  `"/products"` and `"/products/123"`, but not `"/products_archive"`
  (`AshQuick.Nav.Info.allowed?/2`). The scope is `nil` for a visitor who is
  not signed in, and should get no routes.
  """
  @callback routes_for(scope :: any()) :: [String.t()]

  @doc """
  Every path that any scope could be granted: all the paths `routes_for/1`
  can return, for every scope.

  It is optional, and nothing reads it during a request. Only
  `mix ash_quick.check` calls it. Its checks between the router, the nav
  and this module ask about every role, and AshQuick has no other way to
  list the roles. For a module without this function, those checks are
  reported as not run. They do not pass.

  Build the list from the place the roles are declared. A list of paths
  written by hand goes out of date when a role is added:

      def all_routes do
        MyApp.Accounts.User
        |> Ash.Resource.Info.attribute(:role)
        |> Map.fetch!(:constraints)
        |> Keyword.fetch!(:one_of)
        |> Enum.flat_map(&routes_for_role/1)
        |> Enum.concat(@common_authed_routes)
        |> Enum.uniq()
      end
  """
  @callback all_routes() :: [String.t()]

  @optional_callbacks all_routes: 0
end
