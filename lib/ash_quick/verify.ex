defmodule AshQuick.Verify do
  @moduledoc false
  # Runs AshQuick's verifiers so that an error fails the build.
  #
  # Spark turns verifier errors into compile warnings. So AshQuick's verifiers
  # are not given to Spark. `AshQuick.Verify.Transformer` registers `verify/2`
  # as an `@after_compile` callback, where a raise is a compile error.
  #
  # `@after_compile` runs once the module is loaded, so reading another module
  # there (the audit store, the actor resource) adds no compile-time dependency.
  #
  # `AshQuick.Test.VerifierErrors` puts a collector pid in the process
  # dictionary under `{AshQuick.Verify, :collector}`. The errors are then sent
  # there and not raised.

  alias Spark.Error.DslError

  @verifiers %{
    AshQuick => [
      AshQuick.Identity.Verifier,
      AshQuick.Versioning.Verifier,
      AshQuick.Bookkeeping.Verifier,
      AshQuick.Audit.Verifier,
      AshQuick.Impersonation.Verifier,
      AshQuick.Lookup.Verifier,
      AshQuick.Print.Verifier,
      AshQuick.Labels.Verifier,
      AshQuick.Forms.Verifier,
      AshQuick.ReadOnlyFields.Verifier,
      AshQuick.PubSub.Verifier
    ],
    AshQuick.Nav.Dsl => [AshQuick.Nav.Verifier]
  }

  @doc false
  # Used by the test that checks no verifier is left out.
  def verifiers, do: @verifiers

  @doc false
  # The `@after_compile` callback.
  def verify(%Macro.Env{module: module}, _bytecode) do
    dsl_state = module.spark_dsl_config()

    errors =
      for extension <- Spark.extensions(module),
          verifier <- Map.get(@verifiers, extension, []),
          error <- run(verifier, dsl_state),
          uniq: true,
          do: error

    case Process.get({__MODULE__, :collector}) do
      pid when is_pid(pid) -> send(pid, {__MODULE__, :errors, module, errors})
      _ -> raise_errors(errors)
    end
  end

  defp run(verifier, dsl_state) do
    case verifier.verify(dsl_state) do
      :ok -> []
      {:error, errors} -> List.wrap(errors)
    end
  end

  defp raise_errors([]), do: :ok
  defp raise_errors([error]), do: raise(error)

  defp raise_errors(errors) do
    raise DslError,
      message:
        "Multiple Errors Occurred\n\n" <>
          Enum.map_join(errors, "\n---\n", &Exception.message/1)
  end
end

defmodule AshQuick.Verify.Transformer do
  @moduledoc false
  # Registers `AshQuick.Verify.verify/2` as the module's `@after_compile`
  # callback. See `AshQuick.Verify`.

  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer

  @impl true
  def transform(dsl_state) do
    {:ok, Transformer.eval(dsl_state, [], quote(do: @after_compile({AshQuick.Verify, :verify})))}
  end
end
