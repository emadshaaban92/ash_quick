defmodule AshQuick.Impersonation do
  @moduledoc """
  Which resource and action impersonation uses.

  A host declares nothing. An impersonation resolves a token to an actor,
  so its resource is always the configured `:actor_resource`. AshQuick
  generates the action on that resource. The resource does not compile
  unless it audits its writes and has an authorizer, because the audit
  entry of the action is the only record of an impersonation, and without
  an authorizer every actor could impersonate anyone.

  `resource?/1` is asked while a resource compiles. `resource!/0` is asked
  on a request, by `AshQuick.Impersonation.Token` and
  `AshQuick.LiveView.BrowserSessionsLive`. `action/0` is the name of the
  action.
  """

  alias AshQuick.Config

  @action :impersonate

  @doc """
  The update action that starting and resolving an impersonation are
  authorized against.

  The name cannot be configured. The action is generated only when the
  resource has none with this name. A host that defines its own
  `:impersonate` action keeps it, and impersonation is authorized against
  that one.
  """
  def action, do: @action

  @doc """
  Whether `dsl_or_resource` is the resource impersonation is generated on.

  Takes a DSL state or a compiled module. It compares two atoms and loads
  no module, so it is safe to call while the actor resource is still
  compiling.
  """
  def resource?(dsl_or_resource) do
    case Config.actor_resource() do
      nil -> false
      actor_resource -> module(dsl_or_resource) == actor_resource
    end
  end

  @doc """
  The resource an impersonation names a record of.

  Raises an `ArgumentError` when `:actor_resource` is not configured, or
  when that resource does not have the action. The second happens when the
  actor resource does not use the AshQuick extension.
  """
  def resource! do
    resource = Config.actor_resource() || raise ArgumentError, unconfigured()

    if offers?(resource) do
      resource
    else
      raise ArgumentError, unavailable(resource)
    end
  end

  defp offers?(resource) do
    Ash.Resource.Info.resource?(resource) and
      not is_nil(Ash.Resource.Info.action(resource, @action))
  end

  defp module(dsl_state) when is_map(dsl_state) do
    Spark.Dsl.Transformer.get_persisted(dsl_state, :module)
  end

  defp module(resource) when is_atom(resource), do: resource

  defp unconfigured do
    """
    Impersonation resolves a token back to an actor, so it needs to know what \
    an actor is:

        config :ash_quick, actor_resource: MyApp.Accounts.User
    """
  end

  defp unavailable(resource) do
    """
    #{inspect(resource)} is the configured `:actor_resource`, so AshQuick \
    generates its `#{inspect(@action)}` action — and it does not have one, which \
    means no transformer ran on it.

    Carry the extension on the actor resource:

        use Ash.Resource,
          extensions: [AshQuick, ...]
    """
  end
end
