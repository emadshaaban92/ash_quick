defmodule AshQuick.Impersonation.NoOp do
  @moduledoc """
  The manual implementation of the generated impersonation action.

  Starting an impersonation writes nothing, because the impersonation lives
  in the browser tab. The action still runs through Ash, so the resource's
  policy is checked and the audit log records who impersonated whom. This
  manual action returns the record unchanged.
  """

  use Ash.Resource.ManualUpdate

  @impl true
  def update(changeset, _opts, _context), do: {:ok, changeset.data}
end
