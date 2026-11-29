defmodule AshQuick.Bookkeeping.Meaningful do
  @moduledoc false
  # Whether an update changes anything besides bookkeeping fields.
  #
  # `AshQuick.Versioning.Lock` bumps `version` and
  # `AshQuick.Bookkeeping.StampWriter` stamps `updated_by` only for such a
  # write, so both ask here.
  #
  # In memory the answer is a boolean. On the atomic path Ash writes every
  # accepted input, unchanged ones included, so the answer is an expression the
  # data layer evaluates.

  require Ash.Expr

  @doc false
  # The in-memory answer. An atomic that is not ignored counts as a change,
  # because it cannot be compared with the row here.
  def meaningful?(changeset, also_ignore \\ []) do
    {attributes, relationships} = changes(changeset, also_ignore)
    atomics = Keyword.drop(changeset.atomics, ignored_attributes(changeset, also_ignore))

    not (attributes == %{} and relationships == %{} and atomics == [])
  end

  @doc false
  # The atomic answer: `nil` when the write cannot be meaningful, `true` when it
  # always is, otherwise an expression that is true when a written value differs
  # from the row's.
  def condition(changeset, also_ignore \\ []) do
    {attributes, relationships} = changes(changeset, also_ignore)

    atomics = Keyword.drop(changeset.atomics, ignored_attributes(changeset, also_ignore))

    if relationships == %{} do
      atomics
      |> Enum.concat(attributes)
      |> Enum.map(fn {key, value} -> differs(changeset.resource, key, value) end)
      |> Enum.reduce(nil, fn
        differs, nil -> differs
        differs, condition -> Ash.Expr.expr(^condition or ^differs)
      end)
    else
      true
    end
  end

  defp changes(%{resource: resource} = changeset, also_ignore) do
    attributes = Map.drop(changeset.attributes, ignored_attributes(changeset, also_ignore))

    relationships =
      Map.drop(
        changeset.relationships,
        AshQuick.Config.versioning_ignored_relationships(resource)
      )

    {attributes, relationships}
  end

  defp ignored_attributes(changeset, also_ignore) do
    also_ignore ++ AshQuick.Config.versioning_ignored_attributes(changeset.resource)
  end

  # Compares like Ash's `atomic_default_condition`. Where the data layer has no
  # `is_distinct_from`, a write from or to `nil` counts as a change.
  defp differs(resource, key, value) do
    ref = Ash.Expr.ref(key)
    distinct = Ash.Expr.expr(is_distinct_from(^value, ^ref))

    cond do
      not Ash.Expr.can_return_nil?(value) and
          not Ash.Resource.Info.attribute(resource, key).allow_nil? ->
        Ash.Expr.expr(^value != ^ref)

      Ash.DataLayer.data_layer_can?(resource, {:filter_expr, distinct}) ->
        distinct

      true ->
        nil_safe_differs(value, ref)
    end
  end

  defp nil_safe_differs(value, ref) do
    Ash.Expr.expr(
      cond do
        is_nil(^value) and is_nil(^ref) -> false
        is_nil(^value) or is_nil(^ref) -> true
        true -> ^value != ^ref
      end
    )
  end
end
