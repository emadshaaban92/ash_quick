defmodule AshQuick.LiveView.EnumOptions do
  @moduledoc """
  The values a field offers to pick from, and the label each one shows.

  Two kinds of type have a fixed set of values:

    * an `Ash.Type.Enum` module, which has its own values and labels
      (`values/0`, `label/1`)
    * an atom with a `one_of` constraint, whose labels are its humanized
      values, as `AshQuick.Labels.name/2` draws a name

  An `Ash.Type.NewType` over one of them counts as the type it wraps. An
  atom without `one_of` has no fixed set, and is typed in like a string.

  When the resource of the field is given, a label the resource declares
  for a value (`label :status, :paid_off, "Paid Off in Full"`, see
  `AshQuick`) is used in place of both. Each label is translated
  (`AshQuick.Labels.translate/2`), under the context of the resource and
  the field when the resource is given.

  Forms, the custom filter, the list page and the details page all read
  their options and labels here, so a value looks the same everywhere.

  These functions are not in `AshQuick.Components`, because every QuickView
  imports that module, and a public function there could clash with a host
  function of the same name.
  """

  alias Ash.Type.NewType
  alias AshQuick.Labels
  alias AshQuick.LiveView.Utils

  @typedoc "A field, or anything with the field's `:type` and `:constraints`."
  @type field :: %{required(:type) => Ash.Type.t(), optional(:constraints) => keyword}

  @doc """
  Whether `field` is picked from a fixed set: `:single` for one value,
  `:array` for a list of values, or `nil` when it has no fixed set.
  """
  @spec kind(field | nil) :: :single | :array | nil
  def kind(%{type: {:array, type}} = field) do
    if values(type, constraints(field)[:items] || []), do: :array
  end

  def kind(%{type: type} = field) do
    if values(type, constraints(field)), do: :single
  end

  def kind(_field), do: nil

  @doc """
  The `{label, value}` pairs that `field` of `resource` offers, in the order
  its type lists them, or `[]` when it has no fixed set. For a list field,
  these are the pairs of one item.
  """
  @spec options(field, Ash.Resource.t() | nil) :: [{String.t(), atom | String.t()}]
  def options(field, resource \\ nil) do
    field
    |> english_options(resource)
    |> Enum.map(fn {label, value} ->
      {Labels.translate(label, context(field, resource)), value}
    end)
  end

  @doc false
  # The pairs before translation. These are the msgids `mix
  # ash_quick.gen.gettext` lists.
  def english_options(field, resource \\ nil) do
    {type, constraints} = item_type(field)

    type
    |> values(constraints)
    |> List.wrap()
    |> Enum.map(&{english_label(type, field, resource, &1), &1})
  end

  @doc false
  # The values `field` offers, or `nil` when it holds no fixed set.
  def values(field) do
    {type, constraints} = item_type(field)
    values(type, constraints)
  end

  @doc """
  The options whose label contains `search`, ignoring case. The text a
  person types into a select is matched against the labels they see, not
  the stored values.
  """
  @spec search([{String.t(), term}], String.t() | nil) :: [{String.t(), term}]
  def search(options, search) when search in [nil, ""], do: options

  def search(options, search) do
    search = String.downcase(search)

    Enum.filter(options, fn {label, _value} ->
      String.contains?(String.downcase(label), search)
    end)
  end

  @doc """
  The translated label of `value` in `field` of `resource`. It is the label
  the resource declares for that value, or else its enum's label when the
  field's type is an `Ash.Type.Enum`, or else the humanized value. The last
  also applies when `field` is `nil`. It is translated with
  `AshQuick.Labels.translate/2`.

  A string that names one of the atoms `field` offers is read as that atom.
  A filter casts its value as Ash compares it (`Ash.Type.coerce/3`), which
  leaves an atom's value as the string it was picked as.
  """
  @spec label(field | nil, atom | String.t(), Ash.Resource.t() | nil) :: String.t()
  def label(field, value, resource \\ nil)

  def label(nil, value, _resource), do: Labels.name(value)

  def label(field, value, resource) do
    {type, constraints} = item_type(field)
    value = offered(values(type, constraints), value)
    type |> english_label(field, resource, value) |> Labels.translate(context(field, resource))
  end

  # The atom in `values` that a string names, or the value as given.
  defp offered(values, value) when is_binary(value) and is_list(values),
    do: Enum.find(values, value, &(is_atom(&1) and Atom.to_string(&1) == value))

  defp offered(_values, value), do: value

  # A value is translated in the context of its resource and field.
  defp context(field, resource), do: Labels.context(resource, Map.get(field, :name))

  defp english_label(type, field, resource, value) do
    Labels.declared(resource, {Map.get(field, :name), value}) ||
      case enum(type) do
        nil -> Utils.humanize(value)
        enum -> enum_label(enum, value)
      end
  end

  # An enum's `label/1` matches only its own values, and an overridden one may
  # answer nil. A stored value the enum no longer lists still shows.
  defp enum_label(enum, value) do
    if value in enum.values(),
      do: enum.label(value) || Utils.humanize(value),
      else: Utils.humanize(value)
  end

  defp item_type(%{type: {:array, type}} = field), do: {type, constraints(field)[:items] || []}
  defp item_type(%{type: type} = field), do: {type, constraints(field)}

  defp constraints(field), do: Map.get(field, :constraints) || []

  defp values(Ash.Type.Atom, constraints), do: constraints[:one_of]

  defp values(type, constraints) when is_atom(type) do
    cond do
      enum = enum(type) ->
        enum.values()

      new_type?(type) ->
        values(NewType.subtype_of(type), NewType.constraints(type, constraints))

      true ->
        nil
    end
  end

  defp values(_type, _constraints), do: nil

  # The `Ash.Type.Enum` module a type is, or wraps through `Ash.Type.NewType`.
  defp enum(type) when is_atom(type) do
    cond do
      not Code.ensure_loaded?(type) -> nil
      Spark.implements_behaviour?(type, Ash.Type.Enum) -> type
      new_type?(type) -> enum(NewType.subtype_of(type))
      true -> nil
    end
  end

  defp enum(_type), do: nil

  defp new_type?(type), do: Code.ensure_loaded?(type) and NewType.new_type?(type)
end
