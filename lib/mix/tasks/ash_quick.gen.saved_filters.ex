if Code.ensure_loaded?(Igniter) do
  defmodule Mix.Tasks.AshQuick.Gen.SavedFilters do
    @example "mix ash_quick.gen.saved_filters"

    @shortdoc "Generates the store of saved list filters and names it in config"

    @moduledoc """
    Generates the store of saved list filters, for an application that
    already has AshQuick installed.

    ```bash
    #{@example}
    #{@example} MyApp.Lists.SavedFilter
    ```

    `mix igniter.install ash_quick` does the same in a new installation.

    The task:

      * generates the store resource and its domain. The default name is
        `MyApp.SavedFilters.SavedFilter`, and the domain is taken from the
        name. A module that already exists is left as it is;
      * writes `config :ash_quick, saved_filter_resource:` into
        `config/config.exs`;
      * queues `mix ash.codegen` for the table. Read the migration before
        you run it.

    As generated, a person reads, renames and deletes only the filters they
    saved. To share filters, widen the store's `:read` policy. See
    `AshQuick.SavedFilter.Store`.

    ## Options

      * `--actor-resource` - The resource a saved filter's owner is.
        Defaults to `config :ash_quick, actor_resource:`.
      * `--repo` - The repo the store's table is in. With one repo in the
        project it is used. With several, the task asks.

    ## After the task

    `mix ash.codegen` must write a migration for the `saved_filters` table.
    When it finds nothing to change, the store's domain is not in your
    app's `ash_domains`: add it there and run `mix ash.codegen` again.
    """

    use Igniter.Mix.Task

    alias AshQuick.Igniter.SavedFilterStore

    @impl Igniter.Mix.Task
    def info(_argv, _parent) do
      %Igniter.Mix.Task.Info{
        group: :ash,
        example: @example,
        positional: [resource: [optional: true]],
        schema: [actor_resource: :string, repo: :string],
        composes: ["ash.gen.domain", "ash.codegen"]
      }
    end

    @impl Igniter.Mix.Task
    def igniter(igniter) do
      resource = SavedFilterStore.resource(igniter, igniter.args.positional[:resource])

      case actor_resource(igniter.args.options[:actor_resource]) do
        nil ->
          Igniter.add_issue(igniter, """
          A saved filter needs an owner, and this project names no actor \
          resource. Pass one: `#{@example} --actor-resource MyApp.Accounts.User`.
          """)

        actor_resource ->
          {igniter, repo} = select_repo(igniter, igniter.args.options[:repo])

          igniter
          |> SavedFilterStore.generate(resource, actor_resource, repo)
          |> SavedFilterStore.configure(resource)
          |> Ash.Igniter.codegen("add_saved_filters")
          |> Igniter.add_notice("""
          #{inspect(resource)} keeps the list filters people save. As \
          generated, a person sees and changes only their own. Widen its \
          `:read` policy to share filters.
          """)
      end
    end

    defp actor_resource(nil), do: AshQuick.Config.actor_resource()
    defp actor_resource(name), do: Igniter.Project.Module.parse(name)

    defp select_repo(igniter, name) when is_binary(name),
      do: {igniter, Igniter.Project.Module.parse(name)}

    defp select_repo(igniter, nil) do
      if Igniter.Project.Deps.has_dep?(igniter, :ash_postgres) do
        Igniter.Libs.Ecto.select_repo(igniter,
          label: "Which repo should the store of saved filters use?"
        )
      else
        {igniter, nil}
      end
    end
  end
else
  defmodule Mix.Tasks.AshQuick.Gen.SavedFilters do
    @shortdoc "Generates the store of saved list filters and names it in config"

    @moduledoc @shortdoc

    use Mix.Task

    @impl Mix.Task
    def run(_argv) do
      Mix.shell().error("""
      The task 'ash_quick.gen.saved_filters' requires igniter to be run.

      Please install igniter and try again.

      For more information, see: https://hexdocs.pm/igniter
      """)

      exit({:shutdown, 1})
    end
  end
end
