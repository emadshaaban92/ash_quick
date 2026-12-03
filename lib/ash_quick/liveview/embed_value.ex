defmodule AshQuick.LiveView.EmbedValue do
  @moduledoc false
  # An embedded resource's value as a plain map, which a page draws and an
  # export writes the way they do a stored map (`AshQuick.LiveView.StoredMap`).
  # An embed has no display label and no page of its own, so it cannot be shown
  # as a record is. A form shows the rows of a disabled sub-form field the same
  # way.

  alias Ash.Type.NewType
  alias AshQuick.AshTypes.Attachment
  alias AshQuick.LiveView.StoredMap

  defmodule Number do
    @moduledoc false
    # A number of an attribute typed as one, which a page groups in the
    # reader's locale. A bare number may come from an untyped map, such as a
    # `:map` attribute, where it may be an id or a year, so it is not
    # grouped. The JSON of the value is the number itself.
    defstruct [:value]

    defimpl Jason.Encoder do
      def encode(%{value: value}, opts), do: Jason.Encode.value(value, opts)
    end
  end

  @doc false
  # Whether `value` is an embed, or a list of them.
  def embed?([first | _rest]), do: embed?(first)

  def embed?(%resource{}),
    do: Ash.Resource.Info.resource?(resource) and Ash.Resource.Info.embedded?(resource)

  def embed?(_value), do: false

  @doc false
  # `value` with every record in it, at any depth, as a map of its public
  # attributes, keyed by name. A list stays a list.
  #
  # A `sensitive?` attribute holds the marker a stored map is masked by, so its
  # value never reaches the page or the file. A private attribute is left out.
  # A number of an integer or a float attribute is a `Number`, so a page can
  # tell it from a number of an untyped map.
  def plain(%Ash.Union{value: value}), do: plain(value)
  def plain(%Attachment.Value{} = value), do: Attachment.Value.display_name(value)

  def plain(%resource{} = record) do
    if Ash.Resource.Info.resource?(resource) do
      resource
      |> Ash.Resource.Info.public_attributes()
      |> Map.new(&{Atom.to_string(&1.name), attribute(&1, Map.get(record, &1.name))})
    else
      record
    end
  end

  def plain(values) when is_list(values), do: Enum.map(values, &plain/1)
  def plain(%{} = map), do: Map.new(map, fn {key, value} -> {key, plain(value)} end)
  def plain(value), do: value

  defp attribute(_attribute, nil), do: nil
  defp attribute(%{sensitive?: true}, _value), do: StoredMap.redacted()

  defp attribute(%{type: type}, value) do
    if numeric?(type), do: typed_number(value), else: plain(value)
  end

  defp numeric?({:array, type}), do: numeric?(type)

  defp numeric?(type) when is_atom(type) do
    type = if NewType.new_type?(type), do: NewType.subtype_of(type), else: type
    type in [Ash.Type.Integer, Ash.Type.Float]
  end

  defp numeric?(_type), do: false

  defp typed_number(values) when is_list(values), do: Enum.map(values, &typed_number/1)
  defp typed_number(value) when is_number(value), do: %Number{value: value}
  defp typed_number(value), do: value
end
