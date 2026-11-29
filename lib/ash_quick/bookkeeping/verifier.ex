defmodule AshQuick.Bookkeeping.Verifier do
  @moduledoc false
  # Refuses to compile a resource whose bookkeeping declaration does not match
  # the fields it has. `AshQuick.Config.versioning_ignored_attributes/1` is
  # built from the declaration, so both directions matter:
  #
  #   * A field declared but absent puts a name in the ignore list that no
  #     changeset can carry.
  #
  #   * A field declared absent but present is left out of the ignore list, so
  #     touching it bumps `version`.
  #
  # An actor field must be a relationship to the configured actor resource. A
  # resource with a `belongs_to :inserted_by, Seller` declares the field absent
  # and keeps it.
  #
  # Timestamps must be `always_select?`, hand-written ones included, because the
  # details header reads them.
  #
  # A writable actor column is refused by `AshQuick.Bookkeeping.Transformer`.
  #
  # All mismatches are reported at once.
  #
  # Checked first: a resource that stamps an actor needs the actor resource to
  # carry the AshQuick extension, because the details header loads the actor's
  # label.
  use Spark.Dsl.Verifier

  alias AshQuick.Bookkeeping.Declaration
  alias Spark.Dsl.Verifier

  @impl true
  def verify(dsl_state) do
    with :ok <- verify_actor_resource(dsl_state) do
      verify_fields(dsl_state)
    end
  end

  defp verify_fields(dsl_state) do
    problems =
      Enum.flat_map(Declaration.timestamps() ++ Declaration.actors(), &problem(dsl_state, &1)) ++
        Enum.flat_map(Declaration.timestamps(), &always_select_problem(dsl_state, &1))

    case problems do
      [] -> :ok
      problems -> {:error, error(dsl_state, problems)}
    end
  end

  # Only a resource that stamps an actor needs this.
  defp verify_actor_resource(dsl_state) do
    destination = AshQuick.Config.actor_resource()

    if stamps_actor?(dsl_state) and not labelling_extension?(dsl_state, destination) do
      {:error, actor_resource_error(dsl_state, destination)}
    else
      :ok
    end
  end

  defp stamps_actor?(dsl_state) do
    Enum.any?(Declaration.actors(), fn key ->
      case Declaration.field(dsl_state, key) do
        nil -> false
        name -> actor_status(dsl_state, name) == :ok
      end
    end)
  end

  # `ensure_compiled/1` waits for the parallel compiler. The actor resource is
  # reached through a variable, so no compile-time dependency is tracked.
  #
  # A module that cannot compile is not ours to report.
  #
  # The actor resource stamps itself. Then its own DSL state is used, because
  # asking the compiler for the module being built would deadlock.
  defp labelling_extension?(dsl_state, destination) do
    if Verifier.get_persisted(dsl_state, :module) == destination do
      AshQuick in Spark.extensions(dsl_state)
    else
      case Code.ensure_compiled(destination) do
        {:module, _} -> AshQuick in Spark.extensions(destination)
        {:error, _} -> true
      end
    end
  end

  # `{:missing, key, name}`: declared but not there. `{:undeclared, key, name}`:
  # there but declared absent. `{:foreign_actor, key, name, destination}`: an
  # actor relationship that points at something else.
  defp problem(dsl_state, key) do
    case Declaration.field(dsl_state, key) do
      nil ->
        default = Declaration.default(key)

        # Only a field that would satisfy the declaration counts as undeclared.
        # A resource with a foreign `:inserted_by` is allowed to declare it
        # absent.
        if status(dsl_state, key, default) == :ok, do: [{:undeclared, key, default}], else: []

      name ->
        case status(dsl_state, key, name) do
          :ok -> []
          :absent -> [{:missing, key, name}]
          {:foreign, destination} -> [{:foreign_actor, key, name, destination}]
        end
    end
  end

  # A missing field is already reported.
  defp always_select_problem(dsl_state, key) do
    with name when not is_nil(name) <- Declaration.field(dsl_state, key),
         %{always_select?: false} <- Ash.Resource.Info.attribute(dsl_state, name) do
      [{:not_always_select, key, name}]
    else
      _ -> []
    end
  end

  defp status(dsl_state, :inserted_at, name), do: attribute_status(dsl_state, name)
  defp status(dsl_state, :updated_at, name), do: attribute_status(dsl_state, name)
  defp status(dsl_state, :inserted_by, name), do: actor_status(dsl_state, name)
  defp status(dsl_state, :updated_by, name), do: actor_status(dsl_state, name)

  defp attribute_status(dsl_state, name) do
    if Ash.Resource.Info.attribute(dsl_state, name), do: :ok, else: :absent
  end

  # A relationship with the right name must also point at the actor resource.
  defp actor_status(dsl_state, name) do
    case Ash.Resource.Info.relationship(dsl_state, name) do
      nil ->
        :absent

      %{destination: destination} ->
        if Declaration.actor_destination?(destination), do: :ok, else: {:foreign, destination}
    end
  end

  defp actor_resource_error(dsl_state, destination) do
    module = Verifier.get_persisted(dsl_state, :module)

    Spark.Error.DslError.exception(
      module: module,
      path: [:ash_quick, :bookkeeping],
      message: """
      #{inspect(module)} stamps an actor, and the configured `:actor_resource` \
      #{inspect(destination)} does not carry the AshQuick extension.

      What one of its records is called is resolved by that extension, and a \
      details header renders who wrote a record by loading exactly that field \
      off the actor. Without it there is nothing to load, and every details \
      page in the app fails rather than this resource.

      Add the extension to the actor resource:

          use Ash.Resource,
            extensions: [AshQuick, ...]
      """
    )
  end

  defp error(dsl_state, problems) do
    module = Verifier.get_persisted(dsl_state, :module)

    Spark.Error.DslError.exception(
      module: module,
      path: [:ash_quick, :bookkeeping],
      message: """
      #{inspect(module)}'s bookkeeping declaration does not match the fields it has:

      #{Enum.map_join(problems, "\n", &describe/1)}

      All four default on, so a resource that does not carry one has to say so:

          ash_quick do
            bookkeeping do
      #{Enum.map_join(problems, "\n", &suggest/1)}
            end
          end

      A timestamp reported as not `always_select?: true` is a different fix: add \
      that option to the attribute itself. AshQuick generates its timestamps with \
      it, so this only reaches a resource writing its own — a generic details \
      header reads the field off records whose select list never mentioned it.

      An actor reported as pointing at another resource is what the opt-out above \
      is for: the declaration means the actor that wrote the record, and AshQuick \
      stamps the actor's id into whatever it names. A `belongs_to` of that name \
      meaning something else keeps its name and stays out of the declaration.
      """
    )
  end

  defp describe({:missing, key, name}) do
    "  #{key} is declared as #{inspect(name)}, which this resource does not define"
  end

  defp describe({:undeclared, key, name}) do
    "  #{key} defaults to #{inspect(name)}, which this resource defines but declares absent"
  end

  defp describe({:not_always_select, key, name}) do
    "  #{key} names #{inspect(name)}, which is not `always_select?: true`"
  end

  defp describe({:foreign_actor, key, name, destination}) do
    "  #{key} names #{inspect(name)}, which is a relationship to #{inspect(destination)} rather than to #{inspect(AshQuick.Config.actor_resource())}"
  end

  defp suggest({:missing, key, _name}), do: "        #{key} false"
  defp suggest({:undeclared, key, name}), do: "        #{key} #{inspect(name)}"
  defp suggest({:not_always_select, key, _name}), do: "        # (#{key}: see below)"
  defp suggest({:foreign_actor, key, _name, _destination}), do: "        #{key} false"
end
