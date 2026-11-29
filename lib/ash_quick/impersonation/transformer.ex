defmodule AshQuick.Impersonation.Transformer do
  @moduledoc false
  # Adds the impersonation update action to the configured `:actor_resource`.
  #
  # The action writes nothing (`AshQuick.Impersonation.NoOp`). It exists so the
  # resource's policy decides who may impersonate whom, and so the audit log
  # records it.
  #
  # A resource that writes its own action with that name keeps it.
  use Spark.Dsl.Transformer

  alias Ash.Resource.Builder
  alias AshQuick.Impersonation

  @impl true
  def after?(AshQuick.Audit.Transformer), do: true
  def after?(_), do: false

  @impl true
  def transform(dsl_state) do
    action = Impersonation.action()

    if Impersonation.resource?(dsl_state) and is_nil(Ash.Resource.Info.action(dsl_state, action)) do
      Builder.add_action(dsl_state, :update, action,
        accept: [],
        # Not atomic: an atomic no-op would skip the changeset the audit entry
        # is built from.
        require_atomic?: false,
        manual: AshQuick.Impersonation.NoOp,
        description: "Authorizes and records one actor standing in for this one. Writes nothing."
      )
    else
      {:ok, dsl_state}
    end
  end
end
