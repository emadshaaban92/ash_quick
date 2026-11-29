defmodule AshQuick.Bookkeeping.StampWriter do
  @moduledoc false
  # Stamps the actor into a `belongs_to` on an update, but only when the update
  # is meaningful (see `AshQuick.Bookkeeping.Meaningful`).
  #
  # `relate_actor(:updated_by)` would stamp every update, so a write that
  # changes nothing would still name a new last writer and move `updated_at`.
  #
  # Otherwise it behaves like `relate_actor/1` with `allow_nil?: false`: no
  # actor is an error on every update.
  #
  # In memory the decision is made in a `before_action` hook. On the atomic path
  # it is an expression: `if <meaningful> do ^actor_id else updated_by_id end`.
  # A global change another extension adds after AshQuick's can write an atomic
  # this never sees.
  #
  # `ignore` names more attributes that do not make a write meaningful, such as
  # the lock's counter.
  use Ash.Resource.Change

  require Ash.Expr

  alias Ash.Error.Changes.InvalidRelationship
  alias AshQuick.Bookkeeping.Meaningful

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    relationship = relationship(changeset, opts)

    case actor do
      nil ->
        no_actor(changeset, relationship)

      actor ->
        actor_id = actor_id(actor, relationship)

        Ash.Changeset.before_action(
          changeset,
          &stamp_if_meaningful(&1, relationship, actor, actor_id, opts),
          prepend?: false
        )
    end
  end

  @impl true
  def atomic(changeset, opts, %{actor: actor}) do
    relationship = relationship(changeset, opts)

    case actor do
      nil ->
        {:error, no_actor_error(relationship)}

      actor ->
        actor_id = actor_id(actor, relationship)
        source = relationship.source_attribute

        case Meaningful.condition(changeset, ignore(opts)) do
          nil ->
            {:ok, changeset}

          true ->
            {:atomic, %{source => actor_id}}

          condition ->
            {:atomic,
             %{
               source =>
                 Ash.Expr.expr(
                   if ^condition do
                     ^actor_id
                   else
                     ^Ash.Expr.ref(source)
                   end
                 )
             }}
        end
    end
  end

  defp stamp_if_meaningful(changeset, relationship, actor, actor_id, opts) do
    if Meaningful.meaningful?(changeset, ignore(opts)) do
      changeset
      |> Ash.Changeset.force_change_attribute(relationship.source_attribute, actor_id)
      |> Ash.Changeset.after_action(fn _changeset, record ->
        {:ok, Map.put(record, relationship.name, actor)}
      end)
    else
      changeset
    end
  end

  defp relationship(changeset, opts) do
    Ash.Resource.Info.relationship(changeset.resource, Keyword.fetch!(opts, :relationship))
  end

  defp ignore(opts), do: Keyword.get(opts, :ignore, [])

  # The actor's key, or the actor itself when it is already a key.
  defp actor_id(actor, relationship) when is_map(actor),
    do: Map.get(actor, relationship.destination_attribute)

  defp actor_id(actor, _relationship), do: actor

  defp no_actor(changeset, relationship) do
    Ash.Changeset.add_error(changeset, no_actor_error(relationship))
  end

  # The same error `relate_actor/1` returns.
  defp no_actor_error(relationship) do
    InvalidRelationship.exception(
      relationship: relationship.name,
      message: "could not relate to actor, as no actor was found (and :allow_nil? is false)"
    )
  end
end
