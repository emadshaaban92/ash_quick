defmodule AshQuick.ReadOnlyFields.Check do
  @moduledoc """
  The behaviour that decides whether an actor may write a read-only field.

  A `read_only` entry names its check with `writable_if:`. AshQuick calls
  `match?/2` with a `%AshQuick.ReadOnlyFields.Check.Context{}`, which holds
  the actor and the tenant, and with the opts given as `{Module, opts}`
  (`[]` when only the module is given). `true` lets the actor write the
  field. `false`, or a raise, keeps it read-only for them.

  ## Example

      defmodule MyApp.Checks.ActorHasPlatformRole do
        @behaviour AshQuick.ReadOnlyFields.Check

        @impl true
        def match?(%{actor: %{platform_roles: roles}}, _opts) when is_list(roles) do
          roles != []
        end

        def match?(_, _), do: false
      end
  """

  defmodule Context do
    @moduledoc """
    The context passed to the check of a read-only field: the actor and the
    tenant.
    """
    defstruct [:actor, :tenant]

    @type t :: %__MODULE__{actor: term(), tenant: term()}
  end

  @callback match?(context :: Context.t(), opts :: keyword()) :: boolean()
end
