defprotocol AshQuick.Scope.ToProvenance do
  @moduledoc """
  Reads from a scope what `Ash.Scope.ToOpts` does not cover.

  Ash's protocol gives the actor, tenant, context, tracer and `authorize?`.
  This one gives the five things AshQuick needs beyond those: the real
  actor behind an impersonation, whether one is in progress, the request's
  IP, the reader's timezone and the actor's locale.

  It is a second protocol, not a copy of Ash's. A scope implements both,
  and `AshQuick.Scope` reads both.

  Do not write the implementations by hand. `use AshQuick.Scope` generates
  this one and the `Ash.Scope.ToOpts` one together, and the module does not
  compile when a field it names is missing.

  Every function returns `{:ok, value}` or `:error`. `:error` means the
  host says nothing about that field, and `AshQuick.Scope` uses the
  default. `{:ok, nil}` is different: it says there is none.
  """

  @doc "The person behind the actor. On `:error`, the actor is used."
  def get_real_actor(scope)

  @doc "Whether the actor and the real actor differ. On `:error`, they are compared."
  def get_impersonating?(scope)

  @doc "The IP the request came from. On `:error`, it is `nil`."
  def get_ip(scope)

  @doc "The reader's timezone. On `:error`, `AshQuick.Config.timezone/0` is used."
  def get_timezone(scope)

  @doc "The actor's locale. On `:error`, `AshQuick.Config.locale/0` is used."
  def get_locale(scope)
end

# Inside an action there is no scope, only a changeset, query or hook context.
# These read the provenance back from the shared context, so audit can record
# who really acted.
defimpl AshQuick.Scope.ToProvenance, for: [Ash.Changeset, Ash.Query, Ash.ActionInput] do
  alias AshQuick.Scope.Provenance

  def get_real_actor(%{context: context}), do: Provenance.fetch(context[:shared], :real_actor)

  def get_impersonating?(%{context: context}),
    do: Provenance.fetch(context[:shared], :impersonating?)

  def get_ip(%{context: context}), do: Provenance.fetch(context[:shared], :ip)
  def get_timezone(%{context: context}), do: Provenance.fetch(context[:shared], :timezone)
  def get_locale(%{context: context}), do: Provenance.fetch(context[:shared], :locale)
end

defimpl AshQuick.Scope.ToProvenance,
  for: [
    Ash.Resource.Actions.Implementation.Context,
    Ash.Resource.Calculation.Context,
    Ash.Resource.Change.Context,
    Ash.Resource.ManualCreate.Context,
    Ash.Resource.ManualCreate.BulkContext,
    Ash.Resource.ManualDestroy.Context,
    Ash.Resource.ManualDestroy.BulkContext,
    Ash.Resource.ManualUpdate.Context,
    Ash.Resource.ManualUpdate.BulkContext,
    Ash.Resource.ManualRelationship.Context,
    Ash.Resource.Preparation.Context,
    Ash.Resource.Validation.Context
  ] do
  alias AshQuick.Scope.Provenance

  def get_real_actor(%{source_context: shared}),
    do: Provenance.fetch(shared[:shared], :real_actor)

  def get_impersonating?(%{source_context: shared}),
    do: Provenance.fetch(shared[:shared], :impersonating?)

  def get_ip(%{source_context: shared}), do: Provenance.fetch(shared[:shared], :ip)
  def get_timezone(%{source_context: shared}), do: Provenance.fetch(shared[:shared], :timezone)
  def get_locale(%{source_context: shared}), do: Provenance.fetch(shared[:shared], :locale)
end

# A bare map works as a scope too, as in `Ash.Scope.ToOpts`: both `%{shared:
# ...}` and `%{context: %{shared: ...}}`.
defimpl AshQuick.Scope.ToProvenance, for: Map do
  alias AshQuick.Scope.Provenance

  def get_real_actor(map), do: Provenance.fetch(shared(map), :real_actor)
  def get_impersonating?(map), do: Provenance.fetch(shared(map), :impersonating?)
  def get_ip(map), do: Provenance.fetch(shared(map), :ip)
  def get_timezone(map), do: Provenance.fetch(shared(map), :timezone)
  def get_locale(map), do: Provenance.fetch(shared(map), :locale)

  defp shared(%{shared: shared}), do: shared
  defp shared(%{context: %{shared: shared}}), do: shared
  defp shared(_map), do: %{}
end
