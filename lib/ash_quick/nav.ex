defmodule AshQuick.Nav do
  @moduledoc """
  The host's navigation: one declaration that the sidebar and the apps grid
  are both drawn from.

      defmodule MyAppWeb.Nav do
        use AshQuick.Nav,
          router: MyAppWeb.Router,
          access_control: MyAppWeb.AccessControl

        nav do
          entry "/scan", label: "Scan", icon: "hero-qr-code"
          entry "/profile", label: "My Profile", icon: "hero-user-circle-solid"

          group "Catalog", ~w(/products /brands /categories),
            icon: "hero-archive-box-solid"
        end
      end

      config :ash_quick, nav: MyAppWeb.Nav

  The nav names two modules. Its QuickViews are found in `:router`, and
  every drawing of it is filtered through `:access_control`. Both are
  optional. Neither is called while the nav compiles, because the router
  compiles the views the nav names, and reading it here would be a compile
  cycle.

  Write both as literal module names. A nav given a module attribute or an
  `Application.compile_env/3` call does not compile. If it did compile,
  `Spark.Dsl` would drop the options, and the nav would not be filtered.

  ## What is declared and what is found

  Do not list paths twice. `AshQuick.Nav.Info` reads the declared router
  for the base path of every `AshQuick.LiveView.Router.quick_view/3` route.
  So every QuickView is already an entry, with a label from its resource
  and a default icon. A declaration adds only what the router cannot know:
  a better label, an icon, a group, or a path the router serves with
  something that is not a QuickView.

  Entries are found in the router, not in the resources, because the
  router serves the request. A path guessed from a resource could differ
  from the route, and a resource with no route would be a dead link.

  With no router declared, the nav holds only what it declares. With no
  declarations, it holds only the routes found, ungrouped: a working
  sidebar with default labels and icons.

  ## Navigation is not authorization

  The nav says what exists, not who may see it. Every drawing of it is
  filtered through the declared `AshQuick.AccessControl`, and a group in
  which the viewer is denied every path is not drawn. With no access
  control declared, nothing is filtered.

  The nav and the access control stay two lists. A test can check that
  they agree: `mix ash_quick.check` reports a declared path the router does
  not serve, and a granted route that no entry covers.
  """

  use Spark.Dsl,
    default_extensions: [extensions: [AshQuick.Nav.Dsl]],
    opt_schema: [
      router: [
        type: :module,
        doc: "The `Phoenix.Router` the QuickViews this nav links to are discovered from."
      ],
      access_control: [
        type: :module,
        doc: """
        A module implementing `AshQuick.AccessControl`, filtering every
        rendering of this nav down to what a scope may navigate to.
        """
      ]
    ]

  # `Spark.Dsl` keeps the options only when the whole list is a quoted literal.
  # Otherwise it silently uses an empty list, and the nav would stop filtering.
  # So the names must be written out.
  defmacro __using__(opts) do
    unless Macro.quoted_literal?(opts) do
      raise ArgumentError, """
      `use #{inspect(__MODULE__)}` takes its options as literals, and these \
      are not:

          #{Macro.to_string(opts)}

      Write the module names out:

          use #{inspect(__MODULE__)},
            router: MyAppWeb.Router,
            access_control: MyAppWeb.AccessControl
      """
    end

    super(opts)
  end

  # Stored on the module rather than called: see the moduledoc on the cycle.
  @impl Spark.Dsl
  def handle_opts(opts) do
    quote do
      @persist {:router, unquote(opts[:router])}
      @persist {:access_control, unquote(opts[:access_control])}
    end
  end
end
