defmodule AshQuick.Audit.Transformer do
  @moduledoc false
  # Attaches `AshQuick.Audit.Change` to every create, update and destroy, unless
  # the resource declared `audit do enabled? false end`.
  #
  # The audit store and embedded resources are never attached to.
  #
  # `only_when_valid?`, so an invalid write records nothing.
  #
  # A resource listing `read_actions` also gets `AshQuick.Audit.Preparation` as
  # a resource-wide preparation that checks the action name itself. So this
  # transformer needs no ordering against the ones that build actions.
  use Spark.Dsl.Transformer

  alias Ash.Resource.Dsl
  alias AshQuick.Audit.Declaration
  alias Spark.Dsl.Transformer

  # Runs first, so the audit change comes before the actor stamps and the lock
  # in the change list.
  @impl true
  def after?(_), do: false

  @impl true
  def before?(_), do: true

  @impl true
  def transform(dsl_state) do
    if Declaration.audits?(dsl_state) do
      {:ok, change} =
        Transformer.build_entity(Dsl, [:changes], :change,
          change: AshQuick.Audit.Change,
          on: [:create, :update, :destroy],
          only_when_valid?: true
        )

      {:ok,
       dsl_state
       |> Transformer.add_entity([:changes], change, type: :append)
       |> add_read_preparation(Declaration.read_actions(dsl_state))}
    else
      {:ok, dsl_state}
    end
  end

  defp add_read_preparation(dsl_state, []), do: dsl_state

  defp add_read_preparation(dsl_state, actions) do
    {:ok, preparation} =
      Transformer.build_entity(Dsl, [:preparations], :prepare,
        preparation: {AshQuick.Audit.Preparation, actions: actions}
      )

    Transformer.add_entity(dsl_state, [:preparations], preparation, type: :append)
  end
end
