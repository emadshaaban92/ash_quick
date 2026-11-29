defmodule AshQuick.Bookkeeping.Transformer do
  @moduledoc false
  # Adds the bookkeeping fields a resource declared and does not define itself:
  # two timestamps, two `belongs_to` relationships to the actor resource, and
  # the changes that stamp them.
  #
  # Each piece is added only if absent, so a resource can keep its own version
  # of any of them.
  use Spark.Dsl.Transformer

  alias Ash.Resource.Change
  alias Ash.Resource.Change.Builtins
  alias Ash.Resource.Dsl
  alias Ash.Resource.Info
  alias AshQuick.Bookkeeping.Declaration
  alias AshQuick.Bookkeeping.StampWriter
  alias AshQuick.Versioning.Declaration, as: VersioningDeclaration
  alias Spark.Dsl.Transformer

  # Runs after `AshQuick.Audit.Transformer` and before
  # `AshQuick.Versioning.Transformer`, so the stamps sit between the audit
  # change and the lock. All three ask to run before everything, so without
  # these names Spark would leave their order to chance.
  @impl true
  def after?(AshQuick.Audit.Transformer), do: true
  def after?(_), do: false

  @impl true
  def before?(AshQuick.Audit.Transformer), do: false
  def before?(_), do: true

  @impl true
  def transform(dsl_state) do
    with :ok <- refuse_writable_actor_columns(dsl_state) do
      {:ok,
       dsl_state
       |> add_timestamp(:inserted_at, :create_timestamp)
       |> add_timestamp(:updated_at, :update_timestamp)
       |> add_actor(:inserted_by)
       |> add_actor(:updated_by)
       # A create stamps both.
       |> add_relate_actor(:inserted_by)
       |> add_relate_actor(:updated_by)}
    end
  end

  # A hand-written actor column must not be writable, or a client could name
  # anyone as the writer through an action that accepts it.
  #
  # Only the column is checked. A relationship that points elsewhere is reported
  # by the verifier.
  defp refuse_writable_actor_columns(dsl_state) do
    case Enum.flat_map(Declaration.actors(), &writable_actor_column(dsl_state, &1)) do
      [] -> :ok
      problems -> {:error, writable_actor_error(dsl_state, problems)}
    end
  end

  defp writable_actor_column(dsl_state, key) do
    with name when not is_nil(name) <- Declaration.field(dsl_state, key),
         %{type: :belongs_to, destination: destination} = relationship <-
           Info.relationship(dsl_state, name),
         true <- Declaration.actor_destination?(destination),
         true <- column_writable?(dsl_state, relationship) do
      [{key, name, relationship.source_attribute}]
    else
      _ -> []
    end
  end

  # A `belongs_to` generates its column later from `attribute_writable?`.
  defp column_writable?(_dsl_state, %{define_attribute?: true} = relationship),
    do: relationship.attribute_writable?

  defp column_writable?(dsl_state, relationship) do
    case Info.attribute(dsl_state, relationship.source_attribute) do
      %{writable?: writable?} -> writable?
      nil -> false
    end
  end

  defp writable_actor_error(dsl_state, problems) do
    module = Transformer.get_persisted(dsl_state, :module)

    Spark.Error.DslError.exception(
      module: module,
      path: [:ash_quick, :bookkeeping],
      message: """
      #{inspect(module)} lets an action write who wrote a record:

      #{Enum.map_join(problems, "\n", &describe_writable/1)}

      A writable column lets a client name anyone as the record's writer \
      through any action accepting it, and the stamp does not overwrite an \
      update that writes only that. Add `writable?: false` to the `belongs_to` \
      when it defines the column, and drop any `attribute_writable? true` \
      there, or add it to the attribute under a `define_attribute? false` \
      one. AshQuick generates its actor relationships that way.
      """
    )
  end

  defp describe_writable({key, name, column}) do
    "  #{key} names #{inspect(name)}, whose column #{inspect(column)} is writable"
  end

  # `always_select?`, because a details header reads the timestamp even when the
  # QuickView's `fields:` does not list it.
  defp add_timestamp(dsl_state, key, entity) do
    case Declaration.field(dsl_state, key) do
      nil ->
        dsl_state

      name ->
        if Info.attribute(dsl_state, name) do
          dsl_state
        else
          {:ok, attribute} =
            Transformer.build_entity(Dsl, [:attributes], entity,
              name: name,
              public?: true,
              always_select?: true
            )

          Transformer.add_entity(dsl_state, [:attributes], attribute, type: :append)
        end
    end
  end

  # Not writable, so no action can accept the column. The stamps use
  # `force_change_attribute/3`, which ignores writability.
  #
  # Nothing is added when the host configures no actor resource.
  #
  # The relationship crosses domains, so it needs the destination's domain. That
  # is read from the actor resource through a variable, so no compile-time
  # dependency is tracked. `nil` comes back only while the actor resource builds
  # its own relationship, which needs no domain.
  defp add_actor(dsl_state, key) do
    with name when not is_nil(name) <- Declaration.field(dsl_state, key),
         nil <- Info.relationship(dsl_state, name),
         destination when not is_nil(destination) <- AshQuick.Config.actor_resource() do
      {:ok, relationship} =
        Transformer.build_entity(Dsl, [:relationships], :belongs_to,
          name: name,
          destination: destination,
          domain: Ash.Resource.Info.domain(destination),
          public?: true,
          writable?: false,
          allow_nil?: false
        )

      Transformer.add_entity(dsl_state, [:relationships], relationship, type: :append)
    else
      _ -> dsl_state
    end
  end

  # Skipped when the resource already stamps this relationship anywhere, in the
  # global block or in one action. Checking only the global block would stamp
  # such a resource twice, and on every create it has.
  #
  # Also skipped when the relationship does not point at the actor resource.
  # `AshQuick.Bookkeeping.Verifier` refuses that resource.
  defp add_relate_actor(dsl_state, key) do
    with name when not is_nil(name) <- Declaration.field(dsl_state, key),
         false <- stamped?(dsl_state, name),
         true <- actor_relationship?(dsl_state, name) do
      Enum.reduce(stamps(dsl_state, key, name), dsl_state, fn {change, on}, dsl_state ->
        # Built through the builtin, so the change carries the same options as a
        # hand-written `change relate_actor(:inserted_by)`, `allow_nil?: false`
        # included.
        {:ok, change} =
          Transformer.build_entity(Dsl, [:changes], :change, change: change, on: on)

        Transformer.add_entity(dsl_state, [:changes], change, type: :append)
      end)
    else
      _ -> dsl_state
    end
  end

  defp stamps(_dsl_state, :inserted_by, name), do: [{Builtins.relate_actor(name), [:create]}]

  # An update stamps `:updated_by` only when it is meaningful. See
  # `AshQuick.Bookkeeping.StampWriter`, which needs a `belongs_to`. Any other
  # kind keeps `relate_actor/1` on every update.
  #
  # The lock's counter is ignored, because the lock sets it after this runs on
  # the atomic path.
  defp stamps(dsl_state, :updated_by, name) do
    case Info.relationship(dsl_state, name) do
      %{type: :belongs_to} ->
        [
          {Builtins.relate_actor(name), [:create]},
          {{StampWriter, relationship: name, ignore: lock_counter(dsl_state)}, [:update]}
        ]

      _ ->
        [{Builtins.relate_actor(name), [:create, :update]}]
    end
  end

  defp lock_counter(dsl_state) do
    if VersioningDeclaration.enabled?(dsl_state),
      do: [VersioningDeclaration.attribute(dsl_state)],
      else: []
  end

  defp actor_relationship?(dsl_state, name) do
    case Info.relationship(dsl_state, name) do
      nil -> false
      %{destination: destination} -> Declaration.actor_destination?(destination)
    end
  end

  defp stamped?(dsl_state, name) do
    global = Transformer.get_entities(dsl_state, [:changes])

    action_level =
      dsl_state
      |> Transformer.get_entities([:actions])
      |> Enum.flat_map(&Map.get(&1, :changes, []))

    Enum.any?(global ++ action_level, &relates_actor?(&1, name))
  end

  defp relates_actor?(%{change: {Change.RelateActor, opts}}, name) do
    Keyword.get(opts, :relationship) == name
  end

  defp relates_actor?(%{change: {StampWriter, opts}}, name) do
    Keyword.get(opts, :relationship) == name
  end

  defp relates_actor?(_change, _name), do: false
end
