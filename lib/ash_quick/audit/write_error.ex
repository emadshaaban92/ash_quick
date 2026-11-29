defmodule AshQuick.Audit.WriteError do
  @moduledoc """
  Raised when the audit store refuses the entry of an audited write or read.

  `AshQuick.Audit.Store` raises it inside the action's transaction, so the
  write that produced the entry is rolled back with it. Auditing exists to
  prevent a record with no row that says who made it. Without the
  rollback, nobody would find such a record until they needed the log.

  It means the store cannot take the row at all. Examples: the store lacks
  a column AshQuick writes, a foreign key points to an actor that is gone,
  the store has a validation that fails, or the database is down. A caller
  cannot fix these for one record, so this is raised, not returned as an
  error of the action.
  """

  defexception [:resource, :store, :errors, :action_type]

  @impl true
  def exception(opts) do
    %__MODULE__{
      resource: opts[:resource],
      store: opts[:store],
      errors: List.wrap(opts[:errors]),
      action_type: opts[:action_type]
    }
  end

  @impl true
  def message(%__MODULE__{resource: resource, store: store, errors: errors} = error) do
    """
    #{inspect(resource)}: the audit entry could not be written to #{inspect(store)}.

    #{consequence(error)}

    The store reported:

    #{describe(errors)}

    An audit store is written on the critical path of every audited action on \
    #{inspect(resource)}, so keep it dumb: no validations, nothing that refuses a row, \
    and every column AshQuick fills present on the resource.
    """
  end

  defp consequence(%__MODULE__{action_type: :read}) do
    "The read it records returns nothing — an audited read that cannot be " <>
      "recorded does not hand its records back."
  end

  defp consequence(_error) do
    "The write it records is rolled back with it — an audited write that " <>
      "cannot be recorded did not happen."
  end

  defp describe([]), do: "(nothing — the batch failed without reporting an error)"

  defp describe(errors), do: Enum.map_join(errors, "\n", &error_message/1)

  defp error_message(%{__exception__: true} = error), do: Exception.message(error)
  defp error_message(error), do: inspect(error)
end
