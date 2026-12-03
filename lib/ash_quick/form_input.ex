defmodule AshQuick.FormInput do
  @moduledoc """
  The behaviour of an input that forms draw for every field of one Ash
  type. The inputs are named in `config :ash_quick, form_inputs:`.

  A QuickView's `form: [widgets: ...]` sets the input of one field on one
  page. This sets the input of a type on every form AshQuick draws: the
  create, update and bulk forms, and the sub-forms of embedded and related
  records, which a page's widgets do not reach.

      config :ash_quick,
        form_inputs: %{
          MyApp.Types.Phone => MyAppWeb.PhoneInput,
          AshMoney.Types.Money => false
        }

  A key is an Ash type: a module, or a short name such as `:money` that
  Ash resolves to a module. A field matches a key when its type is that
  type, or an `Ash.Type.NewType` built on it, at any depth. The field's own
  type is tried first, then each type under it, and the first one in the
  map wins. So a `MyApp.Types.Price` built on `AshMoney.Types.Money` gets
  the money input, unless the map names `MyApp.Types.Price` itself.

  A list matches only a key that is a list, such as
  `{:array, MyApp.Types.Phone}`. A key that names no Ash type raises an
  `ArgumentError`, when a QuickView compiles or when a form is drawn.

  A value is a module that implements this behaviour, or `false`. `false`
  turns off AshQuick's own input for the type, so the field gets the plain
  text input. AshQuick has one input of its own, which the map can replace
  or turn off:

    * `AshMoney.Types.Money` — `AshQuick.FormInput.Money`, an amount box and
      a currency select.

  ## Which input a field gets

  The first of these that applies:

    1. the page's `form: [widgets: ...]` entry for the field
    2. the password input of a `sensitive?` field, which never shows the
       stored value
    3. this map
    4. AshQuick's other inputs (a record picker, a select over a fixed set
       of values, an upload, a date picker, the plain text input)

  ## The component

  `c:render/1` is a function component. It gets the same assigns as
  AshQuick's own inputs:

    * `@field` — the Ash attribute or argument
    * `@phx_field` — the `Phoenix.HTML.FormField`
    * `@form` — the `AshPhoenix.Form`
    * `@resource`, `@scope` and `@uploads`
    * `@label` and `@help` — the field's label and help text, as the
      form's `AshQuick.FormState` holds them
    * `@required` — whether the field is marked required
    * `@attrs` — extra HTML attributes for its input, from
      `AshQuick.FormState.put_attrs/3`

  The component draws the field's label, help and errors itself.
  `<.input help={@help} />` from `AshQuick.Components` draws all three. The
  form's grid has four columns, so `sm:col-span-2` is half.

  The callback is named `render/1`, not `input/1`, so that the module can
  import `AshQuick.Components.input/1` and draw with it.

  The component posts what the type casts, and Ash gets it as posted. An
  input that posts a nested map (`form[phone][number]`) posts a map to Ash.
  There is one exception: a field that holds a `Money`, or any NewType of
  it. Whatever input draws it, the digits of a posted `amount` are read as
  for a number: Arabic-Indic and Persian digits as 0-9, and a decimal comma
  as a point.

  The map is read each time a form is drawn. A QuickView also reads it when
  it compiles, to know which lists its forms can save. So set it in
  `config.exs`. A change to it does not recompile the QuickViews. After you
  add or remove the entry of a list, run `mix compile --force` so the check
  sees it.
  """

  @doc "Draws the field's input, label, help and errors."
  @callback render(assigns :: map()) :: Phoenix.LiveView.Rendered.t()

  # Written as a bare name: AshQuick does not depend on `ash_money`.
  @built_in %{AshMoney.Types.Money => AshQuick.FormInput.Money}

  @doc false
  # The module that draws `field`, or nil. It is the input named for the first
  # type in the field's NewType chain.
  def module(field) do
    case named(field) do
      nil -> nil
      {type, module} -> loaded!(type, module)
    end
  end

  @doc false
  def validate_config! do
    for {type, module} <- configured(), module, do: loaded!(type, module)
    :ok
  end

  @doc false
  # Whether an input is named for `field`. Does not load the module, because a
  # QuickView asks at compile time.
  def named?(field), do: named(field) != nil

  defp named(%Ash.Resource.Attribute{type: type}), do: named_for(type)
  defp named(%Ash.Resource.Actions.Argument{type: type}), do: named_for(type)
  defp named(_field), do: nil

  defp named_for(type) do
    inputs = Map.merge(@built_in, configured())

    # `false` stops the walk too, so a NewType turned off does not get the input
    # of the type under it.
    case Enum.find(chain(type), &Map.has_key?(inputs, &1)) do
      nil -> nil
      type -> if inputs[type], do: {type, inputs[type]}
    end
  end

  # The field's type, then each type it is a NewType of, one step at a time.
  # `Ash.Type.NewType.subtype_of/1` would jump to the last.
  defp chain({:array, type}), do: type |> chain() |> Enum.map(&{:array, &1})

  defp chain(type) when is_atom(type) do
    type = Ash.Type.get_type(type)

    if Ash.Type.NewType.new_type?(type),
      do: [type | chain(type.subtype_of())],
      else: [type]
  end

  defp chain(_type), do: []

  defp configured do
    case Application.get_env(:ash_quick, :form_inputs, %{}) do
      inputs when is_map(inputs) ->
        Map.new(inputs, fn {type, input} -> {key!(type), validate!(type, input)} end)

      other ->
        raise ArgumentError,
              "config :ash_quick, form_inputs: must be a map of Ash type => module or false, " <>
                "got: #{inspect(other)}"
    end
  end

  # A key must name a type, so a misspelt one is caught. A built-in's key is
  # accepted without its type being loaded.
  defp key!(type) do
    key = key(type)

    if Map.has_key?(@built_in, key) or Ash.Type.ash_type?(key),
      do: key,
      else:
        raise(ArgumentError, """
        config :ash_quick, form_inputs: names #{inspect(type)}, which is no Ash type. \
        A key is an Ash type: a module, a short name Ash resolves, or a list of one.
        """)
  end

  defp key({:array, type}), do: {:array, key(type)}
  defp key(type) when is_atom(type), do: Ash.Type.get_type(type)
  defp key(type), do: type

  defp validate!(_type, false), do: false
  defp validate!(_type, module) when is_atom(module) and module not in [nil, true], do: module

  defp validate!(type, other) do
    raise ArgumentError,
          "config :ash_quick, form_inputs: maps #{inspect(type)} to #{inspect(other)}; " <>
            "a value is a module implementing AshQuick.FormInput, or false"
  end

  defp loaded!(type, module) do
    if Code.ensure_loaded?(module) and function_exported?(module, :render, 1),
      do: module,
      else:
        raise(ArgumentError, """
        config :ash_quick, form_inputs: names #{inspect(module)} for #{inspect(type)}, \
        which defines no render/1. A form input is a module implementing \
        AshQuick.FormInput, whose render/1 is a function component.
        """)
  end
end
