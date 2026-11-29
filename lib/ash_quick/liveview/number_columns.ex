defmodule AshQuick.LiveView.NumberColumns do
  @moduledoc false
  # The list's number columns: an integer, float, decimal or `Money`, on the
  # resource or through a relationship path, including host types built on
  # those. Their cells and headers are right-aligned with digits of one width. A
  # number reads left to right on a right-to-left page too, so the column is
  # pinned to the right there as well.
  #
  # A column drawn by a widget and a number with a fixed set of values are left
  # alone.

  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.QuickField

  @number_types [Ash.Type.Integer, Ash.Type.Float, Ash.Type.Decimal]

  # Written as a bare name: AshQuick does not depend on AshMoney.
  @money_type AshMoney.Types.Money

  @doc false
  # The `QuickField.data_field/1` names of the number columns in `fields`.
  def columns(fields, resource) do
    for %QuickField{widget: nil, path: path} = field <- fields,
        number?(resource, path),
        do: QuickField.data_field(field)
  end

  defp number?(resource, name) when is_atom(name) do
    case Ash.Resource.Info.field(resource, name) do
      # An aggregate has no type on its struct. Ash works it out.
      %Ash.Resource.Aggregate{} = aggregate ->
        case Ash.Resource.Info.aggregate_type(resource, aggregate) do
          {:ok, type} -> number_type?(type)
          _ -> false
        end

      %{type: type} = field ->
        number_type?(type) and EnumOptions.kind(field) == nil

      _ ->
        false
    end
  end

  defp number?(resource, [{relationship, nested}]) when is_atom(nested) or is_list(nested) do
    case Ash.Resource.Info.relationship(resource, relationship) do
      %{destination: destination} -> number?(destination, nested)
      nil -> false
    end
  end

  defp number?(_resource, _path), do: false

  defp number_type?({:array, _type}), do: false

  defp number_type?(type) do
    type = Ash.Type.get_type(type)

    type =
      if Ash.Type.NewType.new_type?(type), do: Ash.Type.NewType.subtype_of(type), else: type

    type in @number_types or type == @money_type
  end
end
