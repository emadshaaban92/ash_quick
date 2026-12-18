if Code.ensure_loaded?(Igniter) do
  defmodule AshQuick.Igniter.SavedFilterStore do
    @moduledoc false
    # Generates the store of saved filters (`AshQuick.SavedFilter.Store`) and
    # names it in config. `mix ash_quick.install` and
    # `mix ash_quick.gen.saved_filters` both call it.

    @doc """
    The store's module: `name` when given, else `SavedFilters.SavedFilter`
    under the application's namespace.
    """
    def resource(igniter, nil),
      do: Igniter.Project.Module.module_name(igniter, "SavedFilters.SavedFilter")

    def resource(_igniter, name), do: Igniter.Project.Module.parse(name)

    @doc """
    Generates `resource` in its domain, owned by `actor_resource`. Skipped
    when the module exists. A saved filter needs an owner, so nothing is
    generated without an actor resource.
    """
    def generate(igniter, _resource, nil, _repo) do
      Igniter.add_notice(igniter, """
      No store of saved filters was generated, because this project names no \
      actor resource and a saved filter needs an owner. Once it has one, run \
      `mix ash_quick.gen.saved_filters --actor-resource MyApp.Accounts.User`.
      """)
    end

    def generate(igniter, resource, actor_resource, repo) do
      domain = domain_of(resource)

      case Igniter.Project.Module.module_exists(igniter, resource) do
        {true, igniter} ->
          igniter

        {false, igniter} ->
          {igniter, owner_key_type} = owner_key_type(igniter, actor_resource)

          igniter
          |> Igniter.compose_task("ash.gen.domain", [inspect(domain), "--ignore-if-exists"])
          |> Igniter.copy_template(
            template(),
            Igniter.Project.Module.proper_location(igniter, resource),
            [
              module: resource,
              domain: domain,
              actor_resource: actor_resource,
              repo: repo,
              owner_key_type: owner_key_type,
              name_max_length: AshQuick.SavedFilter.Store.name_max_length()
            ],
            on_exists: :skip
          )
          |> Ash.Domain.Igniter.add_resource_reference(domain, resource)
          |> warn_without_data_layer(resource, repo)
      end
    end

    # A generator, run by a developer on a module name they typed: the atom
    # it makes is one module of their own project.
    # sobelow_skip ["DOS.ModuleConcat"]
    defp domain_of(resource) do
      resource |> Module.split() |> Enum.drop(-1) |> Module.concat()
    end

    @doc "Names `resource` as `:saved_filter_resource` in `config.exs`."
    def configure(igniter, resource) do
      Igniter.Project.Config.configure(
        igniter,
        "config.exs",
        :ash_quick,
        [:saved_filter_resource],
        resource
      )
    end

    # Ash gives a `belongs_to` a `:uuid` source attribute unless told
    # otherwise, which does not compile against an integer key. So an integer
    # key is written as `attribute_type :integer`. The compiled resource is
    # asked first. A resource that only exists in the project's files is read
    # as text.
    defp owner_key_type(igniter, actor_resource) do
      if Code.ensure_loaded?(actor_resource) and Ash.Resource.Info.resource?(actor_resource) do
        {igniter, compiled_key_type(actor_resource)}
      else
        case Igniter.Project.Module.find_module(igniter, actor_resource) do
          {:ok, {igniter, source, _zipper}} ->
            integer? = Rewrite.Source.get(source, :content) =~ "integer_primary_key"
            {igniter, if(integer?, do: :integer)}

          {:error, igniter} ->
            {igniter, nil}
        end
      end
    end

    defp compiled_key_type(actor_resource) do
      with [key] <- Ash.Resource.Info.primary_key(actor_resource),
           %{type: Ash.Type.Integer} <- Ash.Resource.Info.attribute(actor_resource, key) do
        :integer
      else
        _other -> nil
      end
    end

    defp warn_without_data_layer(igniter, _resource, repo) when not is_nil(repo), do: igniter

    defp warn_without_data_layer(igniter, resource, _repo) do
      Igniter.add_warning(igniter, """
      #{inspect(resource)} was generated without a data layer, because this \
      project has no Ecto repo to point one at.

      As it stands no saved filter is kept anywhere. Give it a data layer \
      before people save filters.
      """)
    end

    defp template do
      :ash_quick
      |> Application.app_dir("priv/templates")
      |> Path.join("ash_quick.install/saved_filter.ex.eex")
    end
  end
end
