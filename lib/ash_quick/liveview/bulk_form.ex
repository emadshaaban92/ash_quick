defmodule AshQuick.LiveView.BulkForm do
  @moduledoc false
  # The form of a bulk action that takes input: one set of values for every
  # selected row.
  #
  # There is no record to build a changeset for, and a blank struct would make
  # validations and changes run against an empty record. So the action is never
  # built. `prepare_source/1` puts an error on the changeset to stop Ash, and
  # the form's source is replaced by one that only casts the inputs and checks
  # the required ones. Anything that depends on a record is checked when the
  # action runs.
  #
  # The form has no sub-forms: `BulkActions.check!/2` refuses an action whose
  # form would draw them. AshPhoenix shows an embed row's errors from its
  # parent's source, and here that source is the replaced one.

  alias Ash.Error.Changes.Required
  alias AshQuick.LiveView.FormUtils
  alias AshQuick.LiveView.Utils

  @doc """
  A blank form for `action` over `resource`.

  A field a field policy hides from the actor on any record is left out: its
  value would go to every selected row, over values the actor may not see on
  some of them. The blank record holds it as `%Ash.ForbiddenField{}`, as a
  read would, so `Utils.form_fields/2` leaves it out the way it does on a
  single record's form.
  """
  def new(resource, action, scope) do
    hidden = hidden_fields(resource, action, scope)

    resource
    |> struct(Map.new(hidden, &{&1, %Ash.ForbiddenField{field: &1, type: :attribute}}))
    |> build(
      action.type,
      action.name,
      [as: "form", prepare_source: &hold/1] ++
        FormUtils.build_opts(resource, action.name, hidden, scope)
    )
    |> check_inputs(action)
  end

  # The accepted attributes, and the attributes that share a name with an
  # argument, that the actor may not see on every record. There are no records
  # here, so a field hidden on only some records is left out too. With no read
  # action to ask, all of them are left out.
  defp hidden_fields(resource, action, scope) do
    named =
      for %{name: name} <- action.arguments,
          Ash.Resource.Info.attribute(resource, name),
          do: name

    fields = Enum.uniq(Map.get(action, :accept, []) ++ named)

    case read_action(resource) do
      nil -> fields
      read -> fields -- Utils.visible_fields(fields, resource, read, scope, filter_is: false)
    end
  end

  defp read_action(resource) do
    Ash.Resource.Info.primary_action(resource, :read) ||
      Enum.find(Ash.Resource.Info.actions(resource), &(&1.type == :read))
  end

  @doc "`form` with `params` posted to it."
  def validate(form, params, action),
    do: form |> AshPhoenix.Form.validate(params) |> check_inputs(action)

  @doc "Whether the posted inputs are all acceptable."
  def valid?(form), do: form.source.valid?

  @doc """
  `form` after a save its inputs refused.

  AshPhoenix marks a form submitted when it submits it, and a bulk form is
  never submitted. Without the mark, an input that shows its error only once
  it was used (`FieldErrors`), such as a picker, would refuse the save and
  show nothing.
  """
  def refused(form), do: %{form | submitted_once?: true}

  @doc "The input the run takes: the action's own inputs, as posted."
  def input(form, resource, action) do
    names = resource |> Ash.Resource.Info.action_inputs(action.name) |> Enum.map(&to_string/1)
    Map.take(form.params || %{}, names)
  end

  defp build(data, :destroy, name, opts), do: AshPhoenix.Form.for_destroy(data, name, opts)
  defp build(data, _update, name, opts), do: AshPhoenix.Form.for_update(data, name, opts)

  defp hold(changeset), do: Ash.Changeset.add_error(changeset, "held: no record to build over")

  defp check_inputs(form, action) do
    params = form.params || %{}

    source =
      form.data
      |> Ash.Changeset.new()
      # `params` lets a field whose value did not cast show it again.
      |> Map.merge(%{
        action: action,
        action_type: action.type,
        domain: form.source.domain,
        params: params
      })
      |> cast_attributes(action, params)
      |> cast_arguments(action, params)

    %{form | source: source, valid?: source.valid?}
  end

  # An attribute left out of the post keeps each row's value, so only a posted
  # one is required.
  defp cast_attributes(changeset, action, params) do
    action
    |> Map.get(:accept, [])
    |> Enum.reduce(changeset, fn name, changeset ->
      case Map.fetch(params, to_string(name)) do
        {:ok, value} ->
          changeset
          |> Ash.Changeset.change_attribute(name, value)
          |> require_value(name, :attribute)

        :error ->
          changeset
      end
    end)
  end

  defp cast_arguments(changeset, action, params) do
    Enum.reduce(action.arguments, changeset, fn argument, changeset ->
      changeset =
        case Map.fetch(params, to_string(argument.name)) do
          {:ok, value} -> Ash.Changeset.set_argument(changeset, argument.name, value)
          :error -> changeset
        end

      if argument.allow_nil? or not is_nil(argument.default),
        do: changeset,
        else: require_value(changeset, argument.name, :argument)
    end)
  end

  defp require_value(changeset, name, type) do
    allow_nil? =
      case type do
        :attribute -> Ash.Resource.Info.attribute(changeset.resource, name).allow_nil?
        :argument -> true
      end

    cond do
      allow_nil? and type == :attribute -> changeset
      errored?(changeset, name) -> changeset
      not is_nil(value(changeset, name, type)) -> changeset
      true -> Ash.Changeset.add_error(changeset, Required.exception(field: name, type: type))
    end
  end

  defp value(changeset, name, :attribute), do: Ash.Changeset.get_attribute(changeset, name)
  defp value(changeset, name, :argument), do: Ash.Changeset.get_argument(changeset, name)

  # A value that failed to cast already has an error.
  defp errored?(changeset, name), do: Enum.any?(changeset.errors, &(Map.get(&1, :field) == name))
end
