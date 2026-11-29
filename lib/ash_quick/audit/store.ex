defmodule AshQuick.Audit.Store do
  @moduledoc """
  Records a batch of writes in the resource's audit store.

  The store is an Ash resource in the host app. `mix igniter.install
  ash_quick` generates it. It is named for one resource under
  `audit do store ... end`, or for the whole app as `:audit_resource`.
  AshQuick writes the rows itself, because `real_actor_id` and `ip` come
  from the `AshQuick.Scope` of the write.

  ## The row

  Every store has these attributes. A resource whose store is missing one
  does not compile:

  #{Enum.map_join(AshQuick.Audit.Row.fields(), "\n", &"  * `#{&1}`")}

  A host that adds its own columns fills them in the store resource's own
  `:create` action, which gets the whole row. AshQuick does not read them.

  ## `changes`

  One more column is optional: `changes`, a `:map` that holds what the
  write changed. It has `from` and `to` for each attribute, and `from` for
  the whole record on a destroy. `AshQuick.Audit.Change` documents what
  goes in it, and when `from` can be out of date.

  For a store without the attribute, the key is left out of the row. It is
  not sent as `nil`, because `Ash.bulk_create` refuses an input the action
  does not have. So a store that does not have the column yet keeps
  working. To turn it on, add the attribute to the store resource and
  generate the migration:

      attribute :changes, :map, allow_nil?: false, default: %{}, public?: true

      $ mix ash.codegen add_audit_log_changes

  A store that has the column must declare it as a `:map`, and its
  `:create` action must accept it. Otherwise the resource does not compile.

  ## Failure

  The rows are written in `after_batch`, inside the action's transaction.
  So when the store refuses the batch, the write that produced it fails,
  and both are rolled back. An audited write that cannot be recorded does
  not happen. This puts the audit table on the path of every write, so keep
  the store simple: no validations, one bulk insert. The insert runs with
  `authorize?: false`, so the store's policies do not apply to it. They
  only decide who else may read or write the store.

  An audited read (`read_actions`, see `AshQuick.Audit.Preparation`) follows
  the same rule. Its rows are written before the records are returned, and
  a store that refuses them fails the read, which returns nothing.
  """

  alias AshQuick.Audit.Declaration
  alias AshQuick.Audit.Row

  @doc """
  Writes a row for each `{subject, record, changes}` tuple. Raises an error
  that names the resource and the store if the store refuses the batch.

  The subject is the changeset of a write, or the query of an audited read,
  already redacted. `changes` is what the write changed. `AshQuick.Audit.Change`
  works it out before it redacts the changeset, and its moduledoc says what
  the map holds. For a read it is `%{}`.
  """
  def write([{subject, _record, _changes} | _] = changes, actor) do
    resource = subject.resource
    store = Declaration.store(resource)

    AshQuick.Telemetry.span(
      [:audit, :write],
      %{
        resource: resource,
        store: store,
        action_type: subject.action.type,
        rows: length(changes)
      },
      fn -> {do_write(changes, actor, resource, store, subject), %{}} end
    )
  end

  defp do_write(changes, actor, resource, store, subject) do
    changes
    |> Enum.map(&Row.build(&1, actor))
    # `rollback_on_error?: false`, so the failure comes back as a result and can
    # be raised as `AshQuick.Audit.WriteError`. A store shares the transaction
    # of the write it records, so the default would abort that transaction here
    # and the caller would only see the store's own error. The raise below still
    # rolls back the action's transaction.
    |> Ash.bulk_create(store, :create,
      actor: actor,
      authorize?: false,
      return_errors?: true,
      stop_on_error?: true,
      rollback_on_error?: false
    )
    |> case do
      %Ash.BulkResult{status: :success} ->
        :ok

      %Ash.BulkResult{errors: errors} ->
        raise AshQuick.Audit.WriteError,
          resource: resource,
          store: store,
          errors: errors,
          action_type: subject.action.type
    end
  end
end
