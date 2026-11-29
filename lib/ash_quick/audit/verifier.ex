defmodule AshQuick.Audit.Verifier do
  @moduledoc false
  # Refuses to compile a resource that audits without a usable store.
  #
  # Without this, a missing or wrong store would fail every write at runtime.
  #
  # Checks for the attached change, not the declaration, so a resource that
  # attaches the change by hand is covered too.
  #
  # The store is checked at compile time, so a host must set `:audit_resource`
  # in `config.exs`, not `runtime.exs`. Only its presence and shape are checked.
  use Spark.Dsl.Verifier

  alias AshQuick.Audit.Declaration
  alias AshQuick.Audit.Row
  alias Spark.Dsl.Verifier

  @unusable """
  Every create, update and destroy on it writes its entry there, so without \
  a usable one the resource does not fail here — it fails on every write, \
  inside the action's transaction.\
  """

  @impl true
  def verify(dsl_state) do
    with :ok <- check_read_actions(dsl_state, Declaration.read_actions(dsl_state)),
         :ok <- check_record_context(dsl_state, Declaration.record_context(dsl_state)) do
      if audits?(dsl_state) do
        dsl_state |> Declaration.store() |> check(dsl_state)
      else
        :ok
      end
    end
  end

  # A name in `read_actions` that is not a read action, or one on a resource
  # that records nothing, would record no reads.
  defp check_read_actions(_dsl_state, []), do: :ok

  defp check_read_actions(dsl_state, names) do
    cond do
      not Declaration.audits?(dsl_state) ->
        {:error, read_error(dsl_state, unaudited_reads(dsl_state))}

      (unknown = Enum.reject(names, &read_action?(dsl_state, &1))) != [] ->
        {:error, read_error(dsl_state, not_read_actions(dsl_state, unknown))}

      true ->
        :ok
    end
  end

  # `record_context` on a resource that writes no row would keep nothing.
  defp check_record_context(_dsl_state, []), do: :ok

  defp check_record_context(dsl_state, _keys) do
    if audits?(dsl_state) do
      :ok
    else
      module = Verifier.get_persisted(dsl_state, :module)

      {:error,
       Spark.Error.DslError.exception(
         module: module,
         path: [:ash_quick, :audit, :record_context],
         message: """
         #{inspect(module)} lists `record_context`, but it records nothing: \
         #{unaudited_reason(dsl_state)}.

         No row would keep the keys it lists, and nothing would say so. Remove \
         `record_context`, or audit the resource.
         """
       )}
    end
  end

  defp read_action?(dsl_state, name) do
    match?(%{type: :read}, Ash.Resource.Info.action(dsl_state, name))
  end

  defp unaudited_reason(dsl_state) do
    cond do
      Ash.Resource.Info.embedded?(dsl_state) ->
        "it is an embedded resource, which has no row of its own for an entry to name"

      not Declaration.enabled?(dsl_state) ->
        "its auditing is turned off (`enabled? false`)"

      true ->
        "it is the audit store, whose own rows are the entries"
    end
  end

  defp unaudited_reads(dsl_state) do
    module = Verifier.get_persisted(dsl_state, :module)

    """
    #{inspect(module)} lists `read_actions`, but it records nothing: \
    #{unaudited_reason(dsl_state)}.

    Its reads would not be recorded, and nothing would say so. Remove \
    `read_actions`, or audit the resource.
    """
  end

  defp not_read_actions(dsl_state, unknown) do
    module = Verifier.get_persisted(dsl_state, :module)
    reads = for %{type: :read, name: name} <- Ash.Resource.Info.actions(dsl_state), do: name

    """
    #{inspect(module)} lists #{fields(unknown)} in `read_actions`, which \
    #{if length(unknown) == 1, do: "is not a read action", else: "are not read actions"} \
    on it.

    `read_actions` records the reads through the actions it names, so a name \
    that is not one records nothing. Its read actions are: \
    #{if reads == [], do: "none", else: fields(reads)}.
    """
  end

  defp read_error(dsl_state, message) do
    Spark.Error.DslError.exception(
      module: Verifier.get_persisted(dsl_state, :module),
      path: [:ash_quick, :audit, :read_actions],
      message: message
    )
  end

  defp check(nil, dsl_state), do: {:error, error(dsl_state, no_store())}

  # `:nofile` means the name resolves to nothing, most likely a typo. Any other
  # reason is a compile failure that is not ours to report.
  #
  # `ensure_compiled/1` waits for the parallel compiler. The store is reached
  # through a variable, so no compile-time dependency is tracked.
  defp check(store, dsl_state) do
    case Code.ensure_compiled(store) do
      {:module, _module} -> check_resource(store, dsl_state)
      {:error, :nofile} -> {:error, error(dsl_state, no_such_module(store))}
      {:error, _reason} -> :ok
    end
  end

  defp check_resource(store, dsl_state) do
    if Ash.Resource.Info.resource?(store) do
      check_create(store, dsl_state)
    else
      {:error, error(dsl_state, not_a_resource(store))}
    end
  end

  # The store is written through its `:create` action.
  defp check_create(store, dsl_state) do
    case Ash.Resource.Info.action(store, :create) do
      nil -> {:error, error(dsl_state, no_create_action(store))}
      action -> check_fields(store, action, dsl_state)
    end
  end

  defp check_fields(store, action, dsl_state) do
    missing = Enum.reject(Row.fields(), &Ash.Resource.Info.attribute(store, &1))
    refused = Row.fields() -- (missing ++ accepted(action))

    if missing == [] and refused == [] do
      check_actor_ids(store, action, dsl_state)
    else
      {:error, error(dsl_state, unwritable(store, missing, refused))}
    end
  end

  # A write with no actor records `actor_id: nil` and `real_actor_id: nil`, so
  # the store must allow `nil` in both.
  defp check_actor_ids(store, action, dsl_state) do
    case Enum.find_value([:actor_id, :real_actor_id], &refuses_nil(store, action, &1)) do
      nil -> check_changes(store, action, dsl_state)
      {field, refusing} -> {:error, error(dsl_state, actor_id_required(store, field, refusing))}
    end
  end

  defp refuses_nil(store, action, field) do
    attribute = Ash.Resource.Info.attribute(store, field)
    argument = Enum.find(action.arguments, &(&1.name == field))

    cond do
      not attribute.allow_nil? ->
        {field, "its `#{field}` attribute"}

      argument && not argument.allow_nil? ->
        {field, "the `#{field}` argument of its `:create` action"}

      true ->
        nil
    end
  end

  # A store may lack the `changes` column. If it has it, it is checked like the
  # others.
  defp check_changes(store, action, dsl_state) do
    case Ash.Resource.Info.attribute(store, :changes) do
      nil -> :ok
      %{type: Ash.Type.Map} -> check_changes_accepted(store, action, dsl_state)
      %{type: type} -> {:error, error(dsl_state, mistyped_changes(store, type))}
    end
  end

  defp check_changes_accepted(store, action, dsl_state) do
    if :changes in accepted(action) do
      :ok
    else
      {:error, error(dsl_state, unaccepted_changes(store))}
    end
  end

  # An argument with the column's name counts as accepting it.
  defp accepted(%{accept: accept, arguments: arguments}) do
    accept ++ Enum.map(arguments, & &1.name)
  end

  defp audits?(dsl_state) do
    Enum.any?(Ash.Resource.Info.changes(dsl_state), &audit_change?/1) or
      Enum.any?(Ash.Resource.Info.actions(dsl_state), fn action ->
        Enum.any?(Map.get(action, :changes) || [], &audit_change?/1)
      end)
  end

  defp audit_change?(%{change: {AshQuick.Audit.Change, _opts}}), do: true
  defp audit_change?(_change), do: false

  defp error(dsl_state, {problem, remedy}) do
    error(dsl_state, {problem, @unusable, remedy})
  end

  defp error(dsl_state, {problem, consequence, remedy}) do
    module = Verifier.get_persisted(dsl_state, :module)

    Spark.Error.DslError.exception(
      module: module,
      path: [:ash_quick, :audit],
      message: """
      #{inspect(module)} is audited, and #{problem}

      #{consequence}

      #{remedy}
      Or stop auditing this resource, which is a decision to keep no record of \
      who changed it:

          ash_quick do
            audit do
              enabled? false
            end
          end

      Where the change is attached to individual actions instead, remove \
      `change AshQuick.Audit.Change` from them.
      """
    )
  end

  defp no_store do
    {"""
     there is no audit store to write to.
     """,
     """
     Generate one, with its domain and its migration:

         mix igniter.install ash_quick

     or point AshQuick at a store you already have, where compilation can see \
     it — in `config.exs` rather than `runtime.exs`:

         config :ash_quick, audit_resource: MyApp.AuditLog

     or per resource, for one that records elsewhere:

         ash_quick do
           audit do
             store MyApp.SecurityLog
           end
         end
     """}
  end

  defp no_such_module(store) do
    {"""
     the configured store #{inspect(store)} does not exist.
     """,
     """
     Check the name against the store you meant, and configure it where \
     compilation can see it — in `config.exs` rather than `runtime.exs`:

         config :ash_quick, audit_resource: MyApp.AuditLog

     or per resource, for one that records elsewhere:

         ash_quick do
           audit do
             store MyApp.SecurityLog
           end
         end

     If there is no store to name yet, generate one, with its domain and its \
     migration:

         mix igniter.install ash_quick
     """}
  end

  defp no_create_action(store) do
    {"""
     the store #{inspect(store)} has no `:create` action to write the row through.
     """,
     """
     AshQuick bulk-inserts every entry through #{inspect(store)}'s `:create` \
     action, so it needs one accepting #{fields(Row.fields())}. Add it, or \
     regenerate the store:

         mix igniter.install ash_quick
     """}
  end

  defp not_a_resource(store) do
    {"""
     the configured store #{inspect(store)} is not an Ash resource.
     """,
     """
     An audit store is a resource with a `:create` action AshQuick bulk-inserts \
     into. `mix igniter.install ash_quick` generates one.
     """}
  end

  defp unwritable(store, missing, refused) do
    {"""
     the store #{inspect(store)} cannot take the row: #{describe(missing, refused)}
     """,
     """
     AshQuick fills #{fields(Row.fields())} on every entry, and writes them \
     through #{inspect(store)}'s `:create` action, so a store that is short one \
     of them refuses the whole batch. Add what is missing to #{inspect(store)}, \
     or regenerate it:

         mix igniter.install ash_quick
     """}
  end

  defp actor_id_required(store, field, refusing) do
    relationship = field |> to_string() |> String.replace_suffix("_id", "")

    {"""
     the store #{inspect(store)} refuses `nil` for `#{field}`: \
     #{refusing} has `allow_nil?: false`.
     """,
     """
     Writes with no actor, such as a background job's, are recorded with \
     `actor_id: nil` and `real_actor_id: nil`. A store that refuses either does \
     not fail here — it fails every one of those writes, inside the action's \
     transaction.\
     """,
     """
     Let #{inspect(store)} take `nil` for `#{field}` — `allow_nil? true` on the \
     attribute, or on the `belongs_to :#{relationship}` relationship it is the \
     source of, and on any `#{field}` argument its `:create` takes:

         belongs_to :#{relationship}, MyApp.Accounts.User do
           allow_nil? true
         end

     then generate the migration:

         mix ash.codegen allow_nil_audit_actor
     """}
  end

  defp mistyped_changes(store, type) do
    {"""
     the store #{inspect(store)} has a `changes` attribute typed \
     #{inspect(type)} rather than `:map`.
     """,
     """
     AshQuick fills `changes` with a map keyed by attribute name — `from` and \
     `to` for everything the write changed — so a column that cannot take a map \
     refuses the whole batch. Declare it as one:

         attribute :changes, :map, allow_nil?: false, default: %{}, public?: true

     Or drop the attribute: `changes` is optional, and a store without it \
     records what the action was given and not what the values were before.
     """}
  end

  defp unaccepted_changes(store) do
    {"""
     the store #{inspect(store)} has a `changes` attribute its `:create` action \
     does not accept.
     """,
     """
     AshQuick fills `changes` on every entry of a store that has the column, so \
     one that will not take it refuses the whole batch — the same `NoSuchInput` \
     a private attribute `accept :*` skips. Accept it, or regenerate the store:

         mix igniter.install ash_quick

     Or drop the attribute: `changes` is optional, and a store without it \
     records what the action was given and not what the values were before.
     """}
  end

  defp describe([], refused), do: "its `:create` action does not accept #{fields(refused)}."

  defp describe(missing, []), do: "it has no #{fields(missing)}."

  defp describe(missing, refused) do
    "it has no #{fields(missing)}, and its `:create` action does not accept #{fields(refused)}."
  end

  defp fields(names), do: Enum.map_join(names, ", ", &"`#{&1}`")
end
