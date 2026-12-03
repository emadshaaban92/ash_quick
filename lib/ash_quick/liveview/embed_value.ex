defmodule AshQuick.LiveView.EmbedValue do
  @moduledoc false
  # An embedded resource's value as a plain map, which a page draws and an
  # export writes the way they do a stored map (`AshQuick.LiveView.StoredMap`).
  # An embed has no display label and no page of its own, so it cannot be shown
  # as a record is. A form shows the rows of a disabled sub-form field the same
  # way.

  alias AshQuick.AshTypes.Attachment
  alias AshQuick.LiveView.StoredMap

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
  defp attribute(_attribute, value), do: plain(value)
end
