defmodule AshQuick.LiveView.SubForms do
  @moduledoc false
  # A single sub-form posted as text (`""`) is left out, because AshPhoenix
  # raises on it.

  @doc false
  # AshPhoenix builds a union sub-form added with no params over the union's
  # first member, but leaves `_union_type` out of its params, so the form
  # posts none. The next validate then raises: params with no `_union_type`
  # name no member. Naming the first member here keeps the same member and
  # makes the form post it.
  def add(form, path, opts \\ []) do
    {parent, [field]} = form |> AshPhoenix.Form.parse_path!(path) |> Enum.split(-1)

    case form |> AshPhoenix.Form.get_form(parent) |> union_members(field) do
      [{first, _config} | _] ->
        params = opts |> Keyword.get(:params, %{}) |> Map.put_new("_union_type", to_string(first))
        AshPhoenix.Form.add_form(form, path, Keyword.put(opts, :params, params))

      _not_a_union ->
        AshPhoenix.Form.add_form(form, path, opts)
    end
  end

  @doc false
  def union_members(%AshPhoenix.Form{resource: resource, action: action}, field) do
    arguments =
      case Ash.Resource.Info.action(resource, action) do
        %{arguments: arguments} -> arguments
        nil -> []
      end

    case Enum.find(arguments, &(&1.name == field)) ||
           Ash.Resource.Info.attribute(resource, field) do
      %{type: type, constraints: constraints} -> members(type, constraints)
      nil -> nil
    end
  end

  def union_members(_form, _field), do: nil

  defp members({:array, type}, constraints), do: members(type, constraints[:items] || [])

  defp members(type, constraints) do
    cond do
      type == Ash.Type.Union ->
        constraints[:types]

      Ash.Type.NewType.new_type?(type) ->
        members(
          Ash.Type.NewType.subtype_of(type),
          Ash.Type.NewType.constraints(type, constraints)
        )

      true ->
        nil
    end
  end

  @doc false
  def validate(form, params, opts \\ []) do
    {form, params} = switch_tagged_members(form, mapped(params, form_keys(form)))
    AshPhoenix.Form.validate(form, params, opts)
  end

  # On a tagged union, the posted tag names the member the user picked. The
  # sub-form was built over the member it was drawn with, and AshPhoenix
  # validates a single sub-form in place: it keeps that member's resource,
  # and its transform writes that member's tag over the posted one, so the
  # pick would snap back. AshPhoenix's way to change a union's member is to
  # remove the sub-form and add it again over the new member.
  #
  # Only single unions on the form itself: AshPhoenix re-validates a matched
  # list row with the transform it was built with, so a row cannot switch,
  # and removing and adding a row would move it to the end.
  defp switch_tagged_members(form, params) do
    source = source(form)

    for {key, opts} <- source.form_keys,
        opts[:type] == :single,
        %{} = posted <- [Map.get(params, to_string(opts[:as] || key))],
        not is_struct(posted),
        %AshPhoenix.Form{} = sub_form <- [source.forms[key]],
        picked when not is_nil(picked) <- [picked_member(source, key, posted)],
        picked != sub_form.params["_union_type"],
        reduce: {form, params} do
      {form, params} ->
        name = to_string(opts[:as] || key)

        {form
         |> AshPhoenix.Form.remove_form([key])
         |> add([key], params: %{"_union_type" => picked}),
         put_in(params, [name, "_union_type"], picked)}
    end
  end

  defp picked_member(form, key, %{"_union_type" => type} = posted) do
    members = union_members(form, key) || []

    with {_name, config} <- Enum.find(members, fn {name, _} -> to_string(name) == type end),
         tag when not is_nil(tag) <- config[:tag],
         value when value not in [nil, ""] <- Map.get(posted, to_string(tag)),
         {picked, _config} <- Enum.find(members, &names_tag?(&1, tag, value)) do
      to_string(picked)
    else
      _ -> nil
    end
  end

  defp picked_member(_form, _key, _posted), do: nil

  defp names_tag?({name, config}, tag, value),
    do: config[:tag] == tag and to_string(config[:tag_value] || name) == to_string(value)

  defp source(%Phoenix.HTML.Form{source: source}), do: source
  defp source(form), do: form

  defp form_keys(%Phoenix.HTML.Form{source: source}), do: source.form_keys
  defp form_keys(form), do: form.form_keys

  defp mapped(params, form_keys) when is_map(params) and not is_struct(params) do
    Enum.reduce(form_keys, params, fn {key, opts}, params ->
      name = to_string(opts[:as] || key)
      mapped_under(params, name, opts[:type], opts[:forms] || [])
    end)
  end

  defp mapped(params, _form_keys), do: params

  defp mapped_under(params, name, type, form_keys) do
    case {type, Map.get(params, name)} do
      {:list, %{} = rows} when not is_struct(rows) ->
        Map.put(params, name, Map.new(rows, fn {at, row} -> {at, mapped(row, form_keys)} end))

      {:list, _rows} ->
        params

      {_single, text} when is_binary(text) ->
        Map.delete(params, name)

      {_single, %{} = row} when not is_struct(row) ->
        Map.put(params, name, mapped(row, form_keys))

      _other ->
        params
    end
  end
end
