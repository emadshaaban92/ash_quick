defmodule AshQuick.Impersonation.Verifier do
  @moduledoc false
  # Refuses to compile an actor resource that cannot record or authorize
  # impersonation.
  #
  # An impersonation writes nothing, so the audit entry is its only record.
  # Auditing must be on. `AshQuick.Audit.Verifier` checks the store.
  #
  # The resource also needs an authorizer. Without one, `Ash.can?/3` says yes to
  # everybody, and QuickView offers the action to everybody.
  use Spark.Dsl.Verifier

  alias AshQuick.Audit.Declaration, as: Audit
  alias AshQuick.Impersonation
  alias Spark.Dsl.Verifier

  @impl true
  def verify(dsl_state) do
    if Impersonation.resource?(dsl_state) do
      check(dsl_state)
    else
      :ok
    end
  end

  defp check(dsl_state) do
    cond do
      not Audit.audits?(dsl_state) -> {:error, error(dsl_state, unaudited())}
      not authorized?(dsl_state) -> {:error, error(dsl_state, unauthorized())}
      true -> :ok
    end
  end

  defp authorized?(dsl_state) do
    Ash.Policy.Authorizer in Verifier.get_persisted(dsl_state, :authorizers, [])
  end

  defp error(dsl_state, {problem, remedy}) do
    module = Verifier.get_persisted(dsl_state, :module)

    Spark.Error.DslError.exception(
      module: module,
      path: [:ash_quick, :impersonation],
      message: """
      #{inspect(module)} is the configured `:actor_resource`, so AshQuick generates \
      its `#{inspect(Impersonation.action())}` action — one privileged actor browsing \
      the application as another. And #{problem}

      #{remedy}
      """
    )
  end

  defp unaudited do
    {"""
     it is not audited.
     """,
     """
     An impersonation writes nothing to either record, so the entry the action \
     leaves is the only record there is that one person browsed as another. \
     Without it the escalation is untraceable.

     Stop excluding this resource from the audit log:

         ash_quick do
           audit do
             enabled? true
           end
         end
     """}
  end

  defp unauthorized do
    {"""
     nothing authorizes that action.
     """,
     """
     Being authorized is the whole of what it does, and on a resource with no \
     authorizer it authorizes nothing at all — every actor may stand in for \
     every other, and QuickView offers the action to all of them. Add one, and a \
     policy saying who may stand in for whom, or that nobody may:

         use Ash.Resource, authorizers: [Ash.Policy.Authorizer]

         policies do
           policy action(#{inspect(Impersonation.action())}) do
             authorize_if MyApp.Checks.ActorIsAdmin
           end
         end
     """}
  end
end
