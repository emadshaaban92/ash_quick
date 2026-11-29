defmodule AshQuick.ReadOnlyFields.StripReadOnlyFields do
  @moduledoc false
  use Ash.Resource.Change

  alias AshQuick.ReadOnlyFields.Check
  alias AshQuick.ReadOnlyFields.Info

  @recorded :ash_quick_read_only_left

  # Runs twice on every create, update and destroy.
  #
  # First (`stage: :action`), before the action's own changes, so none of them
  # reads a refused input. It records what each refused attribute was left as.
  #
  # Then (`stage: :global`), after the action's changes. It leaves arguments
  # alone, because resolving a function default twice could give two values. It
  # clears a refused attribute only when a change moved it, and puts back what
  # the first run left. It also adds a `before_action` hook that checks again,
  # so a hook that writes the field is undone too. Hooks added by later global
  # changes are not undone.
  #
  # An action without the first run (added by another extension later) gets only
  # the global run, which strips in full. The verifier refuses one whose own
  # changes could read a refused input first.
  @impl true
  def change(changeset, opts, context), do: run(changeset, opts, context, true)

  # The same on the atomic path, without the `before_action` recheck, because an
  # atomic write runs no such hook. `Ash.Changeset.clear_change/2` clears both
  # `attributes` and `atomics`.
  @impl true
  def atomic(changeset, opts, context), do: {:ok, run(changeset, opts, context, false)}

  defp run(changeset, opts, context, hook?) do
    refused = refused_fields(changeset, context)
    hook = if hook?, do: refused, else: []

    cond do
      opts[:stage] != :global ->
        changeset |> strip(refused) |> record(refused)

      strips_itself?(changeset.action) ->
        changeset |> recheck(refused) |> recheck_before_action(hook)

      true ->
        changeset |> strip(refused) |> record(refused) |> recheck_before_action(hook)
    end
  end

  defp recheck_before_action(changeset, []), do: changeset

  # Added whenever `change/3` runs. A non-atomic write runs the hooks whatever
  # `require_atomic?` says.
  defp recheck_before_action(changeset, refused),
    do: Ash.Changeset.before_action(changeset, &recheck(&1, refused))

  defp refused_fields(changeset, context) do
    check_context = %Check.Context{actor: context.actor, tenant: context.tenant}

    changeset.resource
    |> Info.read_only_fields(changeset.action.name)
    |> Enum.reject(fn read_only -> Info.check_passes?(read_only.writable_if, check_context) end)
    |> Enum.map(& &1.field)
  end

  defp strip(changeset, refused) do
    Enum.reduce(refused, changeset, fn field, cs ->
      cs
      |> clear_attribute(field)
      |> clear_argument(field)
    end)
  end

  # Written fresh for every refused field, so a caller cannot plant a value
  # under this context key.
  defp record(changeset, refused) do
    left = Map.new(refused, &{&1, attribute_state(changeset, &1)})
    previous = changeset.context[:private][@recorded] || %{}

    Ash.Changeset.set_context(changeset, %{private: %{@recorded => Map.merge(previous, left)}})
  end

  defp recheck(changeset, refused) do
    recorded = changeset.context[:private][@recorded] || %{}

    Enum.reduce(refused, changeset, fn field, cs ->
      case Map.fetch(recorded, field) do
        {:ok, left} -> restore_if_moved(cs, field, left)
        :error -> cs |> clear_attribute(field) |> clear_argument(field)
      end
    end)
  end

  # A create fills function defaults after the action's changes and before its
  # hooks. That is not a write, so it is left alone. (ETS fills them again on
  # insert, so only Postgres shows the difference.)
  defp restore_if_moved(changeset, field, {:error, :error, false} = left) do
    if field in changeset.defaults,
      do: changeset,
      else: restore_if_changed(changeset, field, left)
  end

  defp restore_if_moved(changeset, field, left),
    do: restore_if_changed(changeset, field, left)

  defp restore_if_changed(changeset, field, left) do
    if attribute_state(changeset, field) == left,
      do: changeset,
      else: restore(changeset, field, left)
  end

  # Whether the value is an Ash default matters too: an upsert only overwrites
  # with attributes that are not defaults.
  defp attribute_state(changeset, field) do
    {Map.fetch(changeset.attributes, field), Keyword.fetch(changeset.atomics, field),
     field in changeset.defaults}
  end

  defp restore(changeset, field, {attribute, atomic, default?}) do
    changeset = Ash.Changeset.clear_change(changeset, field)

    changeset =
      case attribute do
        {:ok, value} -> Ash.Changeset.force_change_attribute(changeset, field, value)
        :error -> changeset
      end

    changeset = if default?, do: mark_default(changeset, field), else: changeset

    case atomic do
      {:ok, expr} -> %{changeset | atomics: Keyword.put(changeset.atomics, field, expr)}
      :error -> changeset
    end
  end

  defp strips_itself?(action) do
    Enum.any?(action.changes, &match?(%{change: {__MODULE__, _}}, &1))
  end

  # A refused input acts as if it was never sent. A cleared attribute gets its
  # default back, a cleared argument its `default`, and a required argument
  # without a default is reported missing.
  defp clear_attribute(changeset, field) do
    attribute = Ash.Resource.Info.attribute(changeset.resource, field)

    if attribute && Ash.Changeset.changing_attribute?(changeset, field) do
      changeset = Ash.Changeset.clear_change(changeset, field)

      case default_of(attribute, changeset.action_type) do
        nil ->
          changeset

        default ->
          changeset
          |> Ash.Changeset.force_change_attribute(field, resolve(default))
          |> mark_default(field)
      end
    else
      changeset
    end
  end

  defp clear_argument(changeset, field) do
    argument = Enum.find(changeset.action.arguments, &(&1.name == field))

    cond do
      not Map.has_key?(changeset.arguments, field) ->
        changeset

      is_nil(argument) ->
        %{changeset | arguments: Map.delete(changeset.arguments, field)}

      not is_nil(argument.default) ->
        %{changeset | arguments: Map.put(changeset.arguments, field, resolve(argument.default))}

      argument.allow_nil? == false and not is_nil(changeset.arguments[field]) ->
        %{changeset | arguments: Map.delete(changeset.arguments, field)}
        |> Ash.Changeset.add_error(
          Ash.Error.Changes.Required.exception(
            resource: changeset.resource,
            field: field,
            type: :argument
          )
        )

      true ->
        %{changeset | arguments: Map.delete(changeset.arguments, field)}
    end
  end

  # `force_change_attribute/3` removes the field from `defaults`, and then an
  # upsert would write it over the existing row. So it is marked again.
  defp mark_default(changeset, field) do
    %{changeset | defaults: Enum.uniq([field | changeset.defaults])}
  end

  defp default_of(attribute, :create), do: attribute.default
  defp default_of(attribute, :update), do: attribute.update_default
  defp default_of(_attribute, _type), do: nil

  defp resolve(default) when is_function(default, 0), do: default.()

  defp resolve({module, function, args}) when is_atom(module) and is_list(args),
    do: apply(module, function, args)

  defp resolve(default), do: default
end
