defmodule AshQuick.Versioning.Lock do
  @moduledoc false
  # The optimistic lock.
  #
  # It is taken only for a meaningful write (see
  # `AshQuick.Bookkeeping.Meaningful`). A destroy is always meaningful. Taking
  # it means the write is refused unless the row still has the version the actor
  # loaded, and the version is bumped.
  #
  # The decision must see the final write. Too early, and a late change goes
  # through unlocked, or a write that ends up a no-op still bumps.
  #
  # Non-atomic (`change/3`): the decision is made in a `before_action` hook
  # added last, on the in-memory changeset.
  #
  # Atomic (`atomic/3`): Ash allows no `before_action` hook, and the lock is a
  # global change that runs after the resource's own. Ash writes every accepted
  # input here, changed or not, so "meaningful" is an expression the data layer
  # evaluates. When it is true the write is filtered on the loaded version and
  # bumps it.
  #
  # Two limits on the atomic path. A global change another extension adds after
  # AshQuick's can write an atomic the lock never sees. And the condition
  # repeats every written expression, so a fragment with a side effect such as
  # `nextval(...)` runs more than once.
  #
  # The atomic path returns `:not_atomic` for a meaningful write whose changeset
  # has `Ash.Changeset.OriginalDataNotAvailable`. That covers a bulk write by
  # query and an `:atomic_batches` bulk write, which cannot be told apart. The
  # stream strategy then locks per record, as Ash's own `OptimisticLock` does.
  #
  # A record nobody loaded (a hand-built `%Post{id: id}`) has the counter's
  # default, not a version anybody saw. Its write is bumped without the check.
  # It is recognised by Ecto's `:built` state together with the default counter.
  # A built record with its own version, `%Post{id: id, version: 3}`, is checked
  # like a loaded one. One given the default version looks the same as one nobody
  # filled in, so it goes unchecked.
  #
  # The locked attribute name comes in `opts`.
  use Ash.Resource.Change

  require Ash.Expr

  alias AshQuick.Bookkeeping.Meaningful

  @impl true
  def change(changeset, opts, _context) do
    attribute = Keyword.fetch!(opts, :attribute)

    Ash.Changeset.before_action(changeset, &apply_lock_if_meaningful(&1, attribute),
      prepend?: false
    )
  end

  @impl true
  def atomic(changeset, opts, _context) do
    attribute = Keyword.fetch!(opts, :attribute)

    case changed_condition(changeset, attribute) do
      nil ->
        {:ok, changeset}

      condition ->
        case changeset.data do
          %Ash.Changeset.OriginalDataNotAvailable{} ->
            {:not_atomic,
             "AshQuick versioning cannot tell a bulk write by query from atomic batches " <>
               "over loaded records, whose versions it would have to check"}

          data ->
            {:ok, atomic_lock(changeset, attribute, loaded_version(data, attribute), condition)}
        end
    end
  end

  # A destroy is always meaningful. Its changeset has no attribute changes, but
  # destroying a stale copy must be refused.
  defp apply_lock_if_meaningful(%{action_type: :destroy} = changeset, attribute) do
    apply_lock(changeset, attribute)
  end

  defp apply_lock_if_meaningful(changeset, attribute) do
    if Meaningful.meaningful?(changeset, [attribute]) do
      apply_lock(changeset, attribute)
    else
      changeset
    end
  end

  defp apply_lock(changeset, attribute) do
    case loaded_version(changeset.data, attribute) do
      nil ->
        Ash.Changeset.atomic_update(
          changeset,
          attribute,
          {:atomic, Ash.Expr.expr(^Ash.Expr.ref(attribute) + 1)}
        )

      current ->
        changeset
        |> Ash.Changeset.filter(Ash.Expr.expr(^Ash.Expr.ref(attribute) == ^current))
        |> Ash.Changeset.force_change_attribute(attribute, current + 1)
    end
  end

  defp loaded_version(%{__meta__: %{state: :built}} = data, attribute) do
    version = Map.get(data, attribute)

    if version == Ash.Resource.Info.attribute(data.__struct__, attribute).default,
      do: nil,
      else: version
  end

  defp loaded_version(data, attribute), do: Map.get(data, attribute)

  # The counter only moves for a meaningful write. The check is a filter, so a
  # stale row gives `Ash.Error.Changes.StaleRecord` for that row alone. An error
  # raised inside the statement would fail every row of a bulk update.
  defp atomic_lock(changeset, attribute, current, true) do
    changeset
    |> Ash.Changeset.atomic_update(
      attribute,
      {:atomic, Ash.Expr.expr(^Ash.Expr.ref(attribute) + 1)}
    )
    |> check_version(attribute, current, nil)
  end

  defp atomic_lock(changeset, attribute, current, condition) do
    changeset
    |> Ash.Changeset.atomic_update(
      attribute,
      {:atomic,
       Ash.Expr.expr(
         if ^condition do
           ^Ash.Expr.ref(attribute) + 1
         else
           ^Ash.Expr.ref(attribute)
         end
       )}
    )
    |> check_version(attribute, current, condition)
  end

  defp check_version(changeset, _attribute, nil, _condition), do: changeset

  defp check_version(changeset, attribute, current, nil) do
    Ash.Changeset.filter(changeset, Ash.Expr.expr(^Ash.Expr.ref(attribute) == ^current))
  end

  defp check_version(changeset, attribute, current, condition) do
    Ash.Changeset.filter(
      changeset,
      Ash.Expr.expr(not (^condition) or ^Ash.Expr.ref(attribute) == ^current)
    )
  end

  # See `AshQuick.Bookkeeping.Meaningful.condition/2`.
  defp changed_condition(%{action_type: :destroy}, _attribute), do: true

  defp changed_condition(changeset, attribute), do: Meaningful.condition(changeset, [attribute])
end
