defmodule AshQuick.Audit.ActorError do
  @moduledoc """
  Raised for an audited write whose actor has no id.

  An audit entry says who changed something, so AshQuick needs an id for the
  store's `actor_id`. It takes the `:id` of an actor that has one. A string
  or an integer is taken as the id itself, so a caller that already has the
  id can pass it.

  An actor without an id cannot be recorded. Examples are an atom that
  stands for "the system", a map of claims, and a struct with no `:id`. The
  write fails, because a row that says nobody did it, when somebody did, is
  worse: it is the entry somebody will look for later.

  A write that nobody is behind should pass no actor at all. That write is
  recorded with `actor_id: nil`. The one exception is a create or an update
  on a resource that stamps the actor in `inserted_by` or `updated_by`: the
  stamp refuses it (see `AshQuick.Audit.Change`).
  """

  defexception [:resource, :actor]

  @impl true
  def exception(opts) do
    %__MODULE__{resource: opts[:resource], actor: opts[:actor]}
  end

  @impl true
  def message(%__MODULE__{resource: resource, actor: actor}) do
    """
    #{inspect(resource)}: the audit entry cannot name the actor it was written by.

    AshQuick was handed:

        #{inspect(actor)}

    An actor without an id cannot be identified, so the actor has to carry an \
    `:id`, or be one. Pass the record (or its id) as the actor. For a write \
    nobody is behind, pass no actor at all — that one is recorded with \
    `actor_id: nil`, on a resource that does not stamp the actor in \
    `inserted_by` or `updated_by`.
    """
  end
end
