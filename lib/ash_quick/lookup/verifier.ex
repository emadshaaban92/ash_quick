defmodule AshQuick.Lookup.Verifier do
  @moduledoc false
  # Refuses to compile a resource whose declared lookup action cannot be used:
  # it does not exist, is not a read, lacks the search argument, or does not
  # paginate with a default limit.
  #
  # Only a resource that wrote the declaration is checked. Whether a resource
  # needs a lookup action depends on what points at it, and
  # `AshQuick.LiveView.QuickView.Options` checks that.

  use Spark.Dsl.Verifier

  alias AshQuick.Lookup.Contract
  alias AshQuick.Lookup.Declaration
  alias Spark.Dsl.Verifier

  @impl true
  def verify(dsl_state) do
    if Declaration.declared?(dsl_state) do
      verify_declared(dsl_state)
    else
      :ok
    end
  end

  defp verify_declared(dsl_state) do
    case Contract.check(dsl_state) do
      :ok ->
        :ok

      {:error, reason} ->
        module = Verifier.get_persisted(dsl_state, :module)

        {:error,
         Spark.Error.DslError.exception(
           module: module,
           path: [:ash_quick, :lookup, :action],
           message:
             Contract.message(
               module,
               Declaration.action(dsl_state),
               reason,
               "This resource declares a `lookup` action AshQuick cannot search through."
             )
         )}
    end
  end
end
