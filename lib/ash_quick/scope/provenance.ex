defmodule AshQuick.Scope.Provenance do
  @moduledoc """
  What AshQuick knows about who is acting, besides the actor Ash already
  has.

  `AshQuick.Scope.provenance/1` builds this struct from a scope. The
  `get_context/1` that `use AshQuick.Scope` generates puts it into the
  shared context of every action. Audit reads it from a changeset, and the
  impersonation banner reads it from the scope.

  ## Fields

    * `:real_actor` — the person behind the actor. It is the actor unless
      someone is impersonating. So it is never `nil` when the actor is set.
    * `:impersonating?` — whether the two differ.
    * `:ip` — where the request came from, or `nil` outside a request (a
      job, a console).
    * `:timezone` and `:locale` — the actor's own. `nil` means the host
      gives none, and the app-wide `AshQuick.Config` values are used. Read
      them with `AshQuick.Scope.timezone/1` and `AshQuick.Scope.locale/1`,
      which apply that default.
  """

  defstruct [:real_actor, :ip, :timezone, :locale, impersonating?: false]

  # The one shared-context key AshQuick uses.
  @context_key :ash_quick

  @doc """
  The key in an action's shared context that holds the provenance.
  """
  def context_key, do: @context_key

  @doc """
  Reads a field of the provenance that a scope put in `shared`. Returns
  `:error` when the scope put none there, as the `AshQuick.Scope.ToProvenance`
  functions do.
  """
  def fetch(%{@context_key => %__MODULE__{} = provenance}, field),
    do: Map.fetch(provenance, field)

  def fetch(_shared, _field), do: :error
end
