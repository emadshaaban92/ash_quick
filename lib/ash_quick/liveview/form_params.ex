defmodule AshQuick.LiveView.FormParams do
  @moduledoc false
  # Shapes a form's params before AshPhoenix reads them: nested and embedded
  # sub-forms, blank secrets, emptied selections and list arguments.
  alias AshQuick.LiveView.Digits
  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.FormInputs
  alias AshQuick.LiveView.SubForms
  alias AshQuick.LiveView.Utils
  alias Ash.Resource.Actions.Argument
  alias Ash.Type

  @doc false
  def transform_nested_params(form, params, _) do
    form
    |> keep_blank_secrets(params)
    |> normalize_digits(form.resource, form.action)
    |> transform_nested_form_params(form)
  end

  # Normalizes the numbers typed into `action`'s number inputs: trimmed, Arabic
  # and Persian digits to ASCII (`Digits.normalize/1`), and a decimal comma to a
  # point on a fraction or `Money` amount. A comma is only converted when it is
  # the only separator and is not followed by exactly three digits: `1,000` is
  # left as typed.
  @doc false
  def normalize_digits(params, resource, action) when is_map(params) do
    case action && action(resource, action) do
      nil ->
        params

      action ->
        action
        |> numeric_inputs(resource)
        |> Enum.reduce(params, &normalize_digits_at/2)
    end
  end

  def normalize_digits(params, _resource, _action), do: params

  defp action(resource, action) when is_atom(action),
    do: Ash.Resource.Info.action(resource, action)

  defp action(_resource, %{arguments: _} = action), do: action
  defp action(_resource, _action), do: nil

  defp normalize_digits_at({name, kind}, params) do
    case Map.fetch(params, name) do
      {:ok, %{"amount" => amount} = money} when kind == :money and is_binary(amount) ->
        Map.put(params, name, Map.put(money, "amount", typed_number(amount, :fraction)))

      {:ok, value} when is_binary(value) and kind != :money ->
        Map.put(params, name, typed_number(value, kind))

      _ ->
        params
    end
  end

  defp typed_number(value, kind) do
    value = value |> String.trim() |> Digits.normalize()

    if kind == :fraction and Regex.match?(~r/\A-?\d+,(\d{1,2}|\d{4,})\z/, value),
      do: String.replace(value, ",", "."),
      else: value
  end

  defp numeric_inputs(action, resource) do
    attributes =
      for name <- Map.get(action, :accept, []),
          attribute = Ash.Resource.Info.attribute(resource, name),
          kind = FormInputs.number_kind(attribute),
          do: {to_string(name), kind}

    arguments =
      for argument <- action.arguments,
          kind = FormInputs.number_kind(argument),
          do: {to_string(argument.name), kind}

    attributes ++ arguments
  end

  # Gives each nested form config a `transform_params` that keeps a blank
  # secret and normalizes digits, before its own. AshPhoenix only runs a nested
  # form's own `transform_params`, so the root's does not see nested inputs.
  @doc false
  def with_nested_transforms(forms) when is_list(forms) do
    Enum.map(forms, fn
      {key, opts} when is_atom(key) and key != :auto? and is_list(opts) ->
        {key, nested_transforms(opts)}

      other ->
        other
    end)
  end

  def with_nested_transforms(forms), do: forms

  defp nested_transforms(opts) do
    opts
    |> own_transforms()
    |> wrap_updater()
  end

  defp own_transforms(opts) do
    opts
    |> Keyword.put(:transform_params, ours_first(opts[:transform_params]))
    |> Keyword.update(:forms, [], &with_nested_transforms/1)
  end

  defp wrap_updater(opts) do
    case opts[:updater] do
      updater when is_function(updater, 1) or is_function(updater, 3) ->
        Keyword.put(opts, :updater, wrapped(updater))

      _ ->
        opts
    end
  end

  # AshPhoenix keeps a union's updater (`save_updates?: false`) in the opts it
  # answers, and calls it again with those opts on every validate. A wrapper
  # around the answer would wrap the wrapper that made it, and since each one
  # calls the one beneath it, the work and the memory would double with every
  # keystroke until the server runs out of memory. So the bare updater is
  # called with itself in place, and only it gets one wrapper back.
  defp wrapped(updater) when is_function(updater, 1) do
    fn opts ->
      given = Keyword.put(opts, :updater, updater)
      rewrap(updater.(given), given, opts, updater)
    end
  end

  defp wrapped(updater) when is_function(updater, 3) do
    fn opts, data, params ->
      given = Keyword.put(opts, :updater, updater)
      rewrap(updater.(given, data, params), given, opts, updater)
    end
  end

  # A union's updater answers the opts it was given as they are when it has no
  # data and no params. Those opts already hold our transforms, and wrapping
  # them again would add a layer on each such call.
  defp rewrap(given, given, opts, _updater), do: opts

  defp rewrap(answered, _given, _opts, updater) do
    answered = own_transforms(answered)

    case answered[:updater] do
      ^updater -> Keyword.put(answered, :updater, wrapped(updater))
      _none_or_its_own -> wrap_updater(answered)
    end
  end

  defp ours_first(transform) do
    fn form, params, type ->
      params =
        form
        |> nested_blank_secrets(params, type)
        |> normalize_digits(form.resource, form.action)

      cond do
        is_function(transform, 3) -> transform.(form, params, type)
        is_function(transform, 2) -> transform.(params, type)
        true -> params
      end
    end
  end

  # A `sensitive?` input never shows the stored value, so on an update a blank
  # one means "unchanged".
  defp keep_blank_secrets(%{type: :update, resource: resource, action: action}, params)
       when is_map(params) do
    resource
    |> sensitive_inputs(action)
    |> Enum.reduce(params, fn name, acc ->
      key = to_string(name)
      if Map.get(acc, key) == "", do: Map.delete(acc, key), else: acc
    end)
  end

  defp keep_blank_secrets(_form, params), do: params

  # The same for a sub-form over a stored row. AshPhoenix transforms its params
  # twice, and the two results go to different places:
  #
  #   * `:validate` gives the params the sub-form keeps, which its inputs draw
  #     and which AshPhoenix reads back as posted when a row is added or
  #     removed. The blank secret is dropped, as on the main form, so these
  #     never hold a stored value.
  #   * `:nested` gives the params the parent's changeset casts. For an embed,
  #     dropping the secret is not enough there. Ash matches a list's embeds by
  #     primary key, and writes a row that has none as a new one, from the
  #     params alone, so the secret would be lost. The stored value is put in
  #     its place.
  #
  # A related record is updated in place, so the dropped key keeps its secret.
  # Its stored value is not put back: a field policy can hide it, and Ash does
  # not cast the `Ash.ForbiddenField` the record then holds.
  defp nested_blank_secrets(form, params, :nested), do: restore_blank_secrets(form, params)
  defp nested_blank_secrets(form, params, _validate), do: keep_blank_secrets(form, params)

  defp restore_blank_secrets(%{type: :update, data: %resource{} = row, action: action}, params)
       when is_map(params) do
    if Ash.Resource.Info.embedded?(resource) do
      for name <- sensitive_attributes(resource, action),
          Map.get(params, to_string(name)) in [nil, ""],
          stored = Map.get(row, name),
          not is_nil(stored),
          reduce: params do
        params -> Map.put(params, to_string(name), stored)
      end
    else
      params
    end
  end

  defp restore_blank_secrets(_form, params), do: params

  defp sensitive_inputs(resource, action) do
    case Ash.Resource.Info.action(resource, action) do
      nil -> []
      action -> accepted_secrets(resource, action) ++ sensitive_arguments(action)
    end
  end

  defp sensitive_attributes(resource, action) do
    case Ash.Resource.Info.action(resource, action) do
      nil -> []
      action -> accepted_secrets(resource, action)
    end
  end

  defp accepted_secrets(resource, action),
    do: for(name <- action.accept, AshQuick.Info.sensitive?(resource, name), do: name)

  defp sensitive_arguments(action),
    do: for(%{sensitive?: true, name: name} <- action.arguments, do: name)

  # A list sub-form is left as AshPhoenix gives it: `[]` when touched and empty,
  # nothing when untouched. An untouched list is not sent to Ash, so an update
  # keeps the record's rows.
  defp transform_nested_form_params(params, form) do
    for {name, opts} <- form.form_keys, opts[:type] == :single, reduce: params do
      params -> handle_empty_nested(params, to_string(name), form, form.forms[name])
    end
  end

  # A new sub-form is judged on the posted value with its bookkeeping left out:
  # `_`-prefixed keys, among them the union member's name, and a tagged
  # member's tag. AshPhoenix has already transformed it here, so a union's
  # plain member is an `%Ash.Union{}`. The sub-form itself still holds the
  # previous post, so only its type and member are read from it.
  defp handle_empty_nested(params, field_name, form, %AshPhoenix.Form{type: :create} = sub_form) do
    tag = union_tag(form, field_name, sub_form)

    empty? =
      case Map.fetch(params, field_name) do
        {:ok, %Ash.Union{value: value}} -> empty_value?(value, tag)
        {:ok, value} when is_map(value) -> empty_value?(value, tag)
        _ -> false
      end

    if empty? and not (is_binary(tag) and stored?(form, field_name)),
      do: Map.put(params, field_name, nil),
      else: params
  end

  # A stored sub-form keeps `_union_type` as a value: Ash's union answers `nil`
  # for a stored member as the member with no value, which AshPhoenix then
  # cannot draw.
  defp handle_empty_nested(params, field_name, _form, _sub_form) do
    case Map.get(params, field_name) do
      %{"_form_type" => _, "_persistent_id" => _} = param_value ->
        if param_value |> Map.drop(["_form_type", "_persistent_id", "_touched"]) |> blank?(),
          do: Map.put(params, field_name, nil),
          else: params

      _ ->
        params
    end
  end

  # A new tagged sub-form over a stored value is a union member the user
  # switched to. Left out, Ash's union would keep the stored member's type with no
  # value, which AshPhoenix then cannot draw; kept, the picked member saves
  # with its fields empty.
  defp stored?(%AshPhoenix.Form{data: %{} = data}, field_name),
    do: not is_nil(Map.get(data, String.to_existing_atom(field_name)))

  defp stored?(_form, _field_name), do: false

  defp blank?(params), do: params |> Map.values() |> Enum.all?(&(&1 in ["", nil]))

  defp empty_value?(value, _tag) when value in [nil, ""], do: true

  defp empty_value?(value, tag) when is_map(value) and not is_struct(value) do
    value
    |> Map.reject(fn {key, _} ->
      String.starts_with?(to_string(key), "_") or to_string(key) == tag
    end)
    |> blank?()
  end

  defp empty_value?(_value, _tag), do: false

  defp union_tag(form, field_name, sub_form) do
    with type when is_binary(type) <- sub_form.params["_union_type"],
         members when is_list(members) <-
           SubForms.union_members(form, String.to_existing_atom(field_name)),
         {_name, config} <- Enum.find(members, fn {name, _} -> to_string(name) == type end),
         tag when not is_nil(tag) <- config[:tag] do
      to_string(tag)
    else
      _ -> nil
    end
  end

  # Fills each list argument over a relationship with the ids of the related
  # records. The embeds drawn as sub-forms are restated in the params
  # (`carry_embedded_params/2`).
  @doc false
  def prefill_form_has_many_args(form, socket) do
    AshPhoenix.Form.arguments(form)
    |> Enum.reduce(form, fn arg, form_acc ->
      prefill_form_has_many_arg(form_acc, socket.assigns.resource, arg)
    end)
  end

  defp prefill_form_has_many_arg(form, resource, arg) do
    with %{destination: _, name: name} = relationship <-
           Utils.argument_to_relationship(arg, resource, form.action),
         records when is_list(records) <- Map.get(form.data, name) do
      key = Utils.list_key(arg, relationship, form.action)
      value = Enum.map(records, &(&1 |> Map.fetch!(key) |> to_string()))

      AshPhoenix.Form.update_params(form, fn params ->
        params |> Map.put(arg.name, value) |> carry_embedded_params(form)
      end)
    else
      _ -> form
    end
  end

  # A change on the action can set an embedded attribute on the changeset.
  # AshPhoenix builds embedded sub-forms from `changeset.data`, so that value
  # would not show. The sub-forms are re-seeded from the changeset's value
  # through params. `carried` is merged under the seeded values, so typed values
  # are kept. By default it is the form's own params: AshPhoenix empties a list
  # sub-form that an earlier validate touched and these params leave out.
  @doc false
  def prefill_changed_embedded_forms(form),
    do: prefill_changed_embedded_forms(form, form.raw_params || %{})

  def prefill_changed_embedded_forms(form, carried) do
    seeded =
      form.form_keys
      |> Enum.flat_map(fn {field, config} ->
        case embedded_change_params(form.source, field, config[:type]) do
          :no_change -> []
          {:ok, params} -> [{field |> to_string(), params}]
        end
      end)
      |> Map.new()

    if map_size(seeded) == 0 do
      form
    else
      AshPhoenix.Form.validate(form, Map.merge(carried, seeded), errors: false)
    end
  end

  defp embedded_change_params(%Ash.Changeset{} = changeset, field, type)
       when type in [:list, :single] do
    with {:ok, value} <- Map.fetch(changeset.attributes, field),
         %{type: attr_type} <- Ash.Resource.Info.attribute(changeset.resource, field),
         true <- Ash.Type.embedded_type?(attr_type) do
      {:ok, embedded_to_params(value)}
    else
      _ -> :no_change
    end
  end

  defp embedded_change_params(_changeset, _field, _type), do: :no_change

  # An embed's value as sub-form params.
  @doc false
  def embedded_params(value), do: embedded_to_params(value)

  # One attribute's value as sub-form params.
  @doc false
  def attribute_param(value, type), do: encode_embedded_value(value, type)

  defp embedded_to_params(values) when is_list(values) do
    Enum.map(values, &embedded_struct_to_params/1)
  end

  defp embedded_to_params(value), do: embedded_struct_to_params(value)

  defp embedded_struct_to_params(nil), do: %{}

  # A `sensitive?` attribute is left out. A sub-form's input draws what its
  # params hold, and a secret input must never show the stored value. A stored
  # row keeps its secret through `restore_blank_secrets/2`.
  defp embedded_struct_to_params(%resource{} = struct) do
    for attr <- Ash.Resource.Info.public_attributes(resource), not attr.sensitive?, into: %{} do
      {attr.name |> to_string(), encode_embedded_value(Map.get(struct, attr.name), attr.type)}
    end
  end

  # An attachment is carried as the JSON its hidden input submits.
  defp encode_embedded_value(nil, _type), do: nil

  defp encode_embedded_value(%AshQuick.AshTypes.Attachment.Value{} = value, _type) do
    Jason.encode!(value)
  end

  defp encode_embedded_value(values, {:array, AshQuick.AshTypes.Attachment})
       when is_list(values) do
    Enum.map(values, &Jason.encode!/1)
  end

  defp encode_embedded_value(value, type) do
    if Ash.Type.embedded_type?(type) do
      embedded_to_params(value)
    else
      value
    end
  end

  # Validating with params that leave out an embedded field clears it. So every
  # embedded field the params do not restate is carried over from the changeset.
  @doc false
  def carry_embedded_params(params, form) do
    Enum.reduce(form.form_keys, params, fn {field, config}, acc ->
      key = field |> to_string()

      with false <- Map.has_key?(acc, key),
           true <- config[:type] in [:list, :single],
           %{type: attr_type} <- Ash.Resource.Info.attribute(form.resource, field),
           true <- Ash.Type.embedded_type?(attr_type) do
        value = Ash.Changeset.get_attribute(form.source, field)
        Map.put(acc, key, embedded_to_params(value))
      else
        _not_a_carried_embed -> acc
      end
    end)
  end

  # An emptied multi-select posts only a `<name>_empty_selection` marker
  # (`AshQuick.LiveView.Picker`). Without reading it, the field would fall back
  # to the record's value.
  @empty_selection "_empty_selection"

  @doc false
  def put_emptied_selections(%{} = params) when not is_struct(params) do
    Enum.reduce(params, %{}, fn {key, value}, acc ->
      case String.split(key, @empty_selection) do
        [name, ""] when name != "" -> Map.put_new(acc, name, [])
        _other -> Map.put(acc, key, put_emptied_selections(value))
      end
    end)
  end

  def put_emptied_selections(value), do: value

  # A list argument missing from the post means "emptied", so it becomes `[]`.
  # Not for an argument the form leaves out as hidden, which would save over a
  # value the reader never saw, and not for one in `held` (hidden or disabled by
  # the form state).
  @doc false
  def maybe_put_has_many(params, form, held \\ []) do
    form
    |> Utils.form_fields()
    |> Enum.reject(&(&1.name in held))
    |> Enum.filter(fn
      %Argument{type: {:array, item_type}} = argument ->
        item_type in [Type.UUID, Type.UUIDv7] or EnumOptions.kind(argument) == :array or
          match?(
            %Ash.Resource.Relationships.ManyToMany{},
            Utils.argument_to_relationship(argument, form.resource, form.action)
          )

      _ ->
        false
    end)
    |> Enum.reduce(params, fn arg, updated_params ->
      updated_params |> Map.put_new(arg.name |> to_string(), [])
    end)
  end
end
