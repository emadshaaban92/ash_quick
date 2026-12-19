defmodule AshQuick.FormState do
  @moduledoc """
  What a QuickView form shows: its fields in the order they are drawn, each
  with its label, its help text, and whether it is hidden, disabled or
  required.

  AshQuick builds the state from the form each time the form changes, and
  passes it to the QuickView's `adjust_form/2` callback. The callback
  returns it changed, and the page draws the form from the result. The
  callback only shapes what the person sees. The rules a save must keep
  belong in the resource.

      defmodule MyAppWeb.OrderLive.Quick do
        use AshQuick.LiveView.QuickView, resource: MyApp.Sales.Order

        alias AshQuick.FormState

        defp adjust_form(%{action: %{name: action}} = state, _options)
             when action in [:create, :update] do
          discount? = FormState.value(state, :kind) == :discount

          state
          |> FormState.hide(:discount_reason, not discount?)
          |> FormState.mark_required(:discount_reason, discount?)
        end

        defp adjust_form(state, _options), do: state
      end

  ## Rebuilt every time

  The state is built again from the form on every event, and the callback
  runs every time. Nothing the callback did on one event is kept for the
  next. So write the whole rule each time, from the values `value/2`
  returns. Never skip a rule: a field the callback does not hide on one
  event is shown again on that event. This is also what keeps the form
  right after a reconnect, when the form is built again from what the page
  still shows.

  The `stage` of the state says when it was built:

    * `:build` — the form opens
    * `:validate` — a change, an upload, a sub-form added or removed, or an
      attachment removed. Also a save that failed with errors on its fields.
    * `:submit` — the form is saved

  ## Narrow only

  The fields are the ones the form would draw without the callback: the
  action's inputs, without those a field policy hides on the record and
  those `read_only_fields` stops the actor from writing.

  The functions here can hide, disable, mark required and relabel these
  fields. They cannot add a field, bring back one Ash left out, or make a
  field Ash requires optional. Only these flags are taken from what the
  callback returns.

  So the fields in the state depend on the actor:

    * A function called with an input of the action that this actor's form
      leaves out does nothing, and `value/2` returns `nil` for it. So one
      callback works for every role.
    * A name that is not an input of the action at all raises an
      `ArgumentError` that lists the form's fields. It is a mistake in the
      callback.

  ## Rules live in the resource

  The callback changes only what is drawn. The server does not check a post
  against it. What the page posts goes to AshPhoenix and the action as it
  is.

    * A hidden or disabled field is not drawn, so the page posts nothing for
      it, and an update keeps the record's value. The server makes sure of
      that where AshPhoenix or Ash would read the missing field as a blank.
      "Sub-forms" below names the one case left, on embed rows.
    * A field marked with `mark_required/3` is drawn as required, and the
      browser asks for a value. The save does not refuse a blank one. Only
      Ash does, for a field Ash requires.
    * A narrowed picker or fixed set offers less, but the save takes
      whatever is posted. See "Picker filters and options" below.
    * A template or widget that draws an input for a hidden or disabled
      field saves what that input posts.
    * An error on a hidden or disabled field has no input to show under, so
      it is shown as a flash.

  The callback runs for QuickView forms only. An API, code that calls the
  action and a post made by hand never run it. So write every rule a save
  must keep in the resource:

      validate present(:discount_reason),
        where: [attribute_equals(:kind, :discount)]

  Hiding a field does not clear it. On an update it keeps the record's
  value. To clear a value when its field no longer applies, use a change. A
  validation would refuse the save, and a form that hides the field could
  never fix it:

      change set_attribute(:discount_reason, nil),
        where: [attribute_does_not_equal(:kind, :discount)]

  ## Guard on the action

  The callback runs for every form the QuickView opens, including a
  destroy's form, which has no inputs. A function called with a field the
  action does not take raises. So match on the actions that take the fields
  you name, as in the example above, and pass any other state through.

  ## Bulk forms

  The callback runs for a bulk action's form too, with the same `action`.
  That form is for every selected row, so it is not built over one of
  them. `bulk?` is `true` on its state, and `false` on every other form's.
  Its `record` is an empty record: it holds no row's values, and its
  primary key is `nil`. So branch on `bulk?` before a rule reads
  `state.record`:

      defp adjust_form(%{action: %{name: :reprice}, bulk?: true} = state, _options) do
        FormState.hide(state, :price)
      end

      defp adjust_form(%{action: %{name: :reprice}} = state, _options) do
        FormState.disable(state, :price, state.record.locked? == true)
      end

  A field hidden or disabled on a bulk form is not posted, so each row
  keeps its own value. A field disabled on a bulk form is drawn as an
  empty read-only box, because there is no row value to show, so hide it
  instead.

  ## Keep it cheap

  The callback runs on every change and at the save. A read in it runs on
  every keystroke that posts, so avoid reads there, or keep them cheap. A
  picker narrowed with `filter/3` reads only when the person opens it, or
  when its filter changes.

  ## Drawing

  The form draws `visible_fields/1`. A disabled field is drawn as its
  value, read-only, as the details page shows it. A widget
  (`form: [widgets: ...]`) gets its field's entry as `@state_field`. A
  custom `action_*` template gets the whole state as
  `@ash_quick_form_state`. Both can follow the flags. A template can pass
  the state to `AshQuick.Components.form_fields/1`, which draws the fields
  as the built-in form does. `state.widgets` holds the QuickView's
  `form: [widgets: ...]`. A sub-form's state has none.

  ## Picker filters and options

  `filter/3` narrows a picker of records (a `belongs_to`, or a list
  argument over a many-to-many) with an Ash filter, on top of the
  relationship's own filters. `options/3` narrows a field picked from a
  fixed set (an `Ash.Type.Enum`, or an atom with `one_of`):

      import Ash.Expr

      country = FormState.value(state, :country)

      state
      |> FormState.filter(:city, expr(country_id == ^country))
      |> FormState.options(:status, [:draft, :submitted])

  A picker searches again only when its filter changes, not when the rest
  of the form changes.

  Both decide what the input offers, not what the save takes. If a change
  narrows a picker so that it no longer offers the current pick, the pick
  is kept, with its own label, and the save takes it. A callback that wants
  it cleared must clear it. A rule about which values may be saved belongs
  in the resource, as a validation:

      validate one_of(:status, [:draft, :submitted]),
        where: [attribute_equals(:kind, :quote)]

  For a picker, that is a validation that reads the picked record. On a
  save, Ash does not check a written key against the relationship's own
  `filter`, the lookup action, whether the record is active, or what the
  actor may read. The picker follows all of those. The save does not.

  ## Sub-forms

  A field drawn as sub-forms (an embed, or a relationship the action
  manages) has a state for each of its sub-forms. `state.forms` maps the
  field's name to the states of its rows, in the order they are drawn. A
  single sub-form is a list of one. `update_each/3` applies a rule to every
  row, and a row reads its parent's values through `state.parent`:

      state
      |> FormState.update_each([:lines], fn line ->
        device? = FormState.value(line, :kind) == :device
        wholesale? = FormState.value(line.parent, :channel) == :wholesale

        line
        |> FormState.hide(:serial, not device?)
        |> FormState.mark_required(:serial, device?)
        |> FormState.disable(:discount, not wholesale?)
      end)

  A path names one field for each level: `[:lines, :parts]` is the parts of
  every line. Rows are built again from the sub-forms on every event, so a
  rule never stays on the wrong row after a row is added or removed.

  A sub-form's flags are drawn like the root's: a hidden or disabled field
  is not drawn on that row, and a required one is drawn as required.

  What an update keeps for a hidden or disabled sub-form field:

    * A stored embed row is saved whole, from what its row posts. For each
      held field the post leaves out, the server posts the row's stored
      value, so the update keeps it.
    * A field drawn as sub-forms that is hidden or disabled on the root,
      and a hidden or disabled field on a related record's row, are left
      out of the save.

  An embed with no primary key is matched to its stored rows by position.
  After a reconnect that follows the removal of a stored row, the page
  draws the stored rows again, so a held field on a row takes the value of
  the stored row at that position. Where each row must keep its own value,
  give the embedded resource a public primary key
  (`uuid_primary_key :id, public?: true`).
  """

  alias Ash.Resource.Relationships.BelongsTo
  alias AshQuick.FormState.Field
  alias AshQuick.Labels
  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.Utils

  @type stage :: :build | :validate | :submit

  @type t :: %__MODULE__{
          stage: stage(),
          resource: module(),
          action: struct(),
          record: struct() | nil,
          bulk?: boolean(),
          scope: term(),
          form: AshPhoenix.Form.t(),
          fields: [Field.t()],
          forms: %{optional(atom()) => [t()]},
          parent: t() | nil,
          widgets: %{optional(atom()) => (map() -> term())}
        }

  @enforce_keys [:stage, :resource, :action, :form, :fields]
  defstruct [
    :stage,
    :resource,
    :action,
    :record,
    :scope,
    :form,
    :parent,
    bulk?: false,
    fields: [],
    forms: %{},
    widgets: %{}
  ]

  @doc """
  The value the form holds for the field `name`, cast by Ash: an atom for an
  enum, a `Decimal` for a decimal, the id for a `belongs_to`. A value that
  does not cast is the posted value as it came.

  The page posts nothing for a field it draws hidden or disabled. So from
  the next event such a field holds the record's value on an update, and
  the default on a create. An input of the action that this actor's form
  leaves out returns `nil`.
  """
  @spec value(t(), atom()) :: term()
  def value(%__MODULE__{} = state, name) do
    case fetch(state, name) do
      %Field{} = field -> input_value(state.form, field)
      nil -> nil
    end
  end

  @doc "The entry for the field `name`, or nil when the form has no such field."
  @spec field(t(), atom()) :: Field.t() | nil
  def field(%__MODULE__{fields: fields}, name), do: Enum.find(fields, &(&1.name == name))

  @doc """
  Hides the field `name` when `condition` is true: it is not drawn, so the
  page posts nothing for it.
  """
  @spec hide(t(), atom(), boolean()) :: t()
  def hide(state, name, condition \\ true)
  def hide(state, name, true), do: update!(state, name, &%{&1 | hidden?: true})
  def hide(state, name, false), do: tap(state, &fetch(&1, name))

  @doc """
  Undoes a `hide/3`. A field Ash leaves out of this actor's form is not in
  the state, so there is nothing to show, and nothing happens.
  """
  @spec show(t(), atom()) :: t()
  def show(state, name), do: update!(state, name, &%{&1 | hidden?: false})

  @doc """
  Marks the field `name` required when `condition` is true: the input is
  drawn required. The save does not refuse a blank value. A validation in
  the resource does (see "Rules live in the resource" above).

  A field Ash already requires stays required either way.
  """
  @spec mark_required(t(), atom(), boolean()) :: t()
  def mark_required(state, name, condition \\ true)
  def mark_required(state, name, true), do: update!(state, name, &%{&1 | required?: true})
  def mark_required(state, name, false), do: tap(state, &fetch(&1, name))

  @doc """
  Disables the field `name` when `condition` is true: it shows its value,
  read-only, and the page posts nothing for it, as for a hidden field.
  """
  @spec disable(t(), atom(), boolean()) :: t()
  def disable(state, name, condition \\ true)
  def disable(state, name, true), do: update!(state, name, &%{&1 | disabled?: true})
  def disable(state, name, false), do: tap(state, &fetch(&1, name))

  @doc "Draws the field `name` with `label`."
  @spec put_label(t(), atom(), String.t()) :: t()
  def put_label(state, name, label) when is_binary(label),
    do: update!(state, name, &%{&1 | label: label})

  @doc "Draws the field `name` with `help` under it, or none when nil."
  @spec put_help(t(), atom(), String.t() | nil) :: t()
  def put_help(state, name, help) when is_binary(help) or is_nil(help),
    do: update!(state, name, &%{&1 | help: help})

  @doc """
  Adds HTML attributes to the input of the field `name`, such as a
  `placeholder`. A plain input takes them (a text, number, date, time,
  password or long text input), and so do the money amount box and a type's
  input from `config :ash_quick, form_inputs:` (`AshQuick.FormInput`). They
  are meant for extra attributes: the input already sets its own `id`,
  `name`, `class` and `aria-*`, and the browser keeps the first of two.
  """
  @spec put_attrs(t(), atom(), keyword()) :: t()
  def put_attrs(state, name, attrs) when is_list(attrs),
    do: update!(state, name, &%{&1 | attrs: Keyword.merge(&1.attrs, attrs)})

  @doc """
  Adds `filter`, an Ash filter expression over the destination, to the
  records the picker of the field `name` offers: a `belongs_to`, or a list
  argument over a many-to-many. It goes on top of the relationship's own
  `filter`s and the lookup action, and each call adds one more.

      import Ash.Expr

      country = FormState.value(state, :country)
      FormState.filter(state, :city, expr(country_id == ^country))

  It decides what the picker offers, not what the save takes: see "Picker
  filters and options" in the moduledoc.

  The picker searches again when the filter is not equal to the one it
  searched with. So a filter that pins a value that changes on every run,
  such as `^DateTime.utc_now()`, searches again on every change to the
  form. Pin a value that stays the same, such as the date.

  A field that picks no records raises an `ArgumentError`, and so does one
  whose destination has no lookup action to read through.
  """
  @spec filter(t(), atom(), term()) :: t()
  def filter(state, name, filter) do
    picker!(state, name, "filter/3")
    update!(state, name, &%{&1 | filters: &1.filters ++ [filter]})
  end

  @doc """
  Narrows the values the field `name` offers, one picked from a fixed set (an
  `Ash.Type.Enum`, or an atom with `one_of`, alone or in a list), to
  `values`, drawn in the order the type lists them. A second call narrows
  what the first left.

      FormState.options(state, :status, [:draft, :submitted])

  It decides what the input offers, not what the save takes.

  A value the type does not list, or a field picked from no fixed set,
  raises an `ArgumentError`.
  """
  @spec options(t(), atom(), [term()]) :: t()
  def options(state, name, values) when is_list(values) do
    case fetch(state, name) do
      %Field{} = field ->
        offered = choice_values!(state, field)
        listed = MapSet.new(offered, &to_string/1)
        given = MapSet.new(values, &to_string/1)

        case Enum.reject(values, &MapSet.member?(listed, to_string(&1))) do
          [] ->
            :ok

          unknown ->
            raise ArgumentError,
                  "#{inspect(name)} of #{inspect(state.resource)}.#{state.action.name} " <>
                    "offers no #{inspect(unknown)}; its values are #{inspect(offered)}"
        end

        update!(state, name, fn field ->
          kept = Enum.filter(field.options || offered, &MapSet.member?(given, to_string(&1)))
          %{field | options: kept}
        end)

      nil ->
        state
    end
  end

  @doc """
  Puts each sub-form state at `path` through `fun`, which returns it changed.

  `path` names a field drawn as sub-forms, then a field of those sub-forms,
  and so on: `[:lines]` reaches every line, `[:lines, :parts]` every part of
  every line. Each state `fun` gets has `parent` set to the state it is a
  sub-form of, as it is when `update_each/3` is called. So `fun` can read
  the parent's values with `value/2`.

  A field this actor's form leaves out does nothing. A name that is not an
  input of the action raises an `ArgumentError`, and so does one that is
  not drawn as sub-forms.
  """
  @spec update_each(t(), [atom()], (t() -> t())) :: t()
  def update_each(%__MODULE__{} = state, [name | rest], fun) when is_function(fun, 1) do
    case fetch(state, name) do
      %Field{kind: :nested} ->
        parent = %{state | forms: %{}}

        rows =
          state.forms
          |> Map.get(name, [])
          |> Enum.map(&update_row(%{&1 | parent: parent}, rest, fun))

        %{state | forms: Map.put(state.forms, name, rows)}

      %Field{} ->
        raise_not_nested(state, name)

      nil ->
        state
    end
  end

  defp update_row(row, [], fun), do: apply_each(row, fun)
  defp update_row(row, rest, fun), do: update_each(row, rest, fun)

  defp apply_each(row, fun) do
    case fun.(row) do
      %__MODULE__{} = returned ->
        returned

      other ->
        raise ArgumentError,
              "the function given to update_each/3 must return an AshQuick.FormState, " <>
                "got: #{inspect(other)}"
    end
  end

  @doc """
  The sub-form states at `path`, in the order they are drawn, as
  `update_each/3` reaches them: `[:lines]` gives every line, `[:lines,
  :parts]` every part of every line. A field this actor's form leaves out
  gives none. A name that is not an input of the action, or one not drawn
  as sub-forms, raises as `update_each/3` does.
  """
  @spec sub_forms(t(), [atom()]) :: [t()]
  def sub_forms(%__MODULE__{} = state, [name | rest]) do
    case fetch(state, name) do
      %Field{kind: :nested} ->
        rows = Map.get(state.forms, name, [])
        if rest == [], do: rows, else: Enum.flat_map(rows, &sub_forms(&1, rest))

      %Field{} ->
        raise_not_nested(state, name)

      nil ->
        []
    end
  end

  defp raise_not_nested(state, name) do
    raise ArgumentError,
          "#{inspect(name)} of #{inspect(state.resource)}.#{state.action.name} " <>
            "is not drawn as sub-forms"
  end

  @doc "The fields the form draws, in order: every field not hidden."
  @spec visible_fields(t()) :: [Field.t()]
  def visible_fields(%__MODULE__{fields: fields}), do: Enum.reject(fields, & &1.hidden?)

  # The field `name`, or nil when this actor's form leaves it out. Raises for a
  # name that is not an input of the action.
  defp fetch(state, name) do
    cond do
      field = field(state, name) ->
        field

      input?(state, name) ->
        nil

      true ->
        raise ArgumentError,
              "the form of #{inspect(state.resource)}.#{state.action.name} has no field " <>
                "#{inspect(name)}; its fields are #{inspect(Enum.map(state.fields, & &1.name))}"
    end
  end

  defp input?(state, name) do
    state.resource
    |> Utils.action_fields(state.action.name)
    |> Enum.any?(&(&1.name == name))
  end

  defp update!(state, name, fun) do
    case fetch(state, name) do
      %Field{} ->
        %{
          state
          | fields: Enum.map(state.fields, &if(&1.name == name, do: fun.(&1), else: &1))
        }

      nil ->
        state
    end
  end

  # The relationship the field `name` picks records of. Raises with `fun` in the
  # message. Nil when this actor's form leaves the field out.
  defp picker!(state, name, fun) do
    case fetch(state, name) do
      %Field{} = field ->
        relationship =
          relationship(state, field) ||
            raise ArgumentError,
                  "#{fun} narrows the records a picker offers, and #{inspect(name)} of " <>
                    "#{inspect(state.resource)}.#{state.action.name} picks no records"

        # Raises here if the lookup action is missing, so the error names the
        # fix.
        Utils.lookup_action!(relationship)
        relationship

      nil ->
        nil
    end
  end

  defp choice_values!(state, field) do
    if EnumOptions.kind(field.source) in [:single, :array] do
      field.source |> EnumOptions.values() |> List.wrap()
    else
      raise ArgumentError,
            "options/3 narrows a field picked from a fixed set, and #{inspect(field.name)} " <>
              "of #{inspect(state.resource)}.#{state.action.name} is not one"
    end
  end

  @doc false
  # The relationship whose records `field` picks: a `belongs_to`, or the
  # many-to-many a list argument edits. Nil for any other field.
  def relationship(_state, %Field{source: %BelongsTo{} = relationship}), do: relationship

  def relationship(state, %Field{source: %Ash.Resource.Actions.Argument{} = source}) do
    case Utils.argument_to_relationship(source, state.resource, state.action.name) do
      %Ash.Resource.Relationships.ManyToMany{} = relationship -> relationship
      _other -> nil
    end
  end

  def relationship(_state, _field), do: nil

  # --- Built by AshQuick ---------------------------------------------------

  @doc false
  # The state of `form` before any hook runs.
  def new(form, stage, opts) do
    scope = opts[:scope]
    widgets = opts[:widgets] || %{}
    resource = form.resource
    action = Ash.Resource.Info.action(resource, form.action)

    fields =
      form
      |> Utils.form_fields(scope)
      |> Enum.map(&new_field(&1, form, widgets))

    state = %__MODULE__{
      stage: stage,
      resource: resource,
      action: action,
      record: if(form.type in [:update, :destroy], do: form.data),
      bulk?: opts[:bulk?] == true,
      scope: scope,
      form: form,
      fields: fields,
      parent: opts[:parent],
      widgets: widgets
    }

    # A sub-form has no widgets.
    sub_opts = [scope: scope, parent: state, bulk?: state.bulk?]

    forms =
      for %Field{kind: :nested, name: name} <- fields, into: %{} do
        rows =
          form.forms
          |> Map.get(name)
          |> List.wrap()
          |> Enum.map(&new(&1, stage, sub_opts))

        {name, rows}
      end

    %{state | forms: forms}
  end

  @doc false
  # Every sub-form state under `state`, each row before its own sub-forms. Those
  # under a hidden or disabled field are left out.
  def taken_sub_forms(%__MODULE__{} = state) do
    for %Field{kind: :nested, hidden?: false, disabled?: false, name: name} <- state.fields,
        row <- Map.get(state.forms, name, []),
        state <- [row | taken_sub_forms(row)],
        do: state
  end

  @doc false
  # The state of the (sub-)form named `name` (`"form[lines][0]"`), or nil.
  def find(%__MODULE__{form: %{name: name}} = state, name), do: state

  def find(%__MODULE__{forms: forms}, name) do
    forms
    |> Map.values()
    |> List.flatten()
    |> Enum.find_value(&find(&1, name))
  end

  @doc false
  # Limits what a hook returned to what AshQuick built: the same fields in the
  # same order, with only the flags a hook may change. A field Ash requires
  # stays required.
  def narrow(%__MODULE__{} = built, %__MODULE__{} = returned) do
    by_name = Map.new(returned.fields, &{&1.name, &1})

    fields =
      Enum.map(built.fields, fn field ->
        case Map.fetch(by_name, field.name) do
          {:ok, %Field{} = got} -> narrow_field(field, got)
          _absent -> field
        end
      end)

    got_forms = if is_map(returned.forms), do: returned.forms, else: %{}

    forms =
      Map.new(built.forms, fn {name, rows} -> {name, narrow_rows(rows, got_forms[name])} end)

    %{built | fields: fields, forms: forms}
  end

  def narrow(%__MODULE__{}, returned) do
    raise ArgumentError,
          "adjust_form/2 must return an AshQuick.FormState, got: #{inspect(returned)}"
  end

  defp narrow_field(field, got) do
    %{
      field
      | hidden?: got.hidden? == true,
        disabled?: got.disabled? == true,
        required?: field.required? or got.required? == true,
        label: if(is_binary(got.label), do: got.label, else: field.label),
        help: if(is_binary(got.help) or is_nil(got.help), do: got.help, else: field.help),
        attrs: if(Keyword.keyword?(got.attrs), do: got.attrs, else: field.attrs),
        filters: if(is_list(got.filters), do: field.filters ++ got.filters, else: field.filters),
        options: narrow_options(field, got.options)
    }
  end

  # A hook can narrow the options, never add one.
  defp narrow_options(field, options) when is_list(options) do
    if EnumOptions.kind(field.source) in [:single, :array],
      do: listed_options(field, options),
      else: field.options
  end

  defp narrow_options(field, _options), do: field.options

  defp listed_options(field, options) do
    given = MapSet.new(options, &to_string/1)

    field.source
    |> EnumOptions.values()
    |> List.wrap()
    |> Enum.filter(&MapSet.member?(given, to_string(&1)))
  end

  # Each row is narrowed by the hook's row with the same form name. A row the
  # hook dropped or replaced is kept as built.
  defp narrow_rows(rows, got) when is_list(got) do
    by_name = for %__MODULE__{form: %{name: name}} = row <- got, into: %{}, do: {name, row}

    Enum.map(rows, fn row ->
      case Map.fetch(by_name, row.form.name) do
        {:ok, got_row} -> narrow(row, got_row)
        :error -> row
      end
    end)
  end

  defp narrow_rows(rows, _got), do: rows

  defp input_value(form, %Field{source: source, inputs: [input | _]}) do
    changeset = form.source

    case source do
      %Ash.Resource.Actions.Argument{name: name} -> Ash.Changeset.get_argument(changeset, name)
      _attribute_or_relationship -> Ash.Changeset.get_attribute(changeset, input)
    end
  end

  defp new_field(source, form, widgets) do
    resource = form.resource

    %Field{
      name: source.name,
      inputs: inputs(source),
      kind: kind(source, form, widgets),
      label: label(source, form),
      help: Labels.help(source, resource, form.action),
      required?: shown_required?(source, form),
      source: source
    }
  end

  defp inputs(%BelongsTo{source_attribute: attribute}), do: [attribute]
  defp inputs(%{name: name}), do: [name]

  defp label(%Ash.Resource.Actions.Argument{} = source, form) do
    case many_to_many(source, form) do
      %{name: name} -> Labels.name(name, form.resource)
      nil -> Labels.name(source.name, form.resource)
    end
  end

  defp label(source, form), do: Labels.name(source.name, form.resource)

  # A secret that an update keeps when left blank is not shown as required.
  defp shown_required?(%{sensitive?: true}, %{type: :update}), do: false
  defp shown_required?(source, _form), do: ash_required?(source)

  defp ash_required?(%{allow_nil?: allow_nil?}), do: not allow_nil?
  defp ash_required?(_source), do: false

  defp many_to_many(source, form) do
    case Utils.argument_to_relationship(source, form.resource, form.action) do
      %Ash.Resource.Relationships.ManyToMany{} = relationship -> relationship
      _ -> nil
    end
  end

  @doc false
  # The input `FormView` draws for the field, in the order it picks one.
  def kind(source, form, widgets) do
    cond do
      is_function(Map.get(widgets, source.name)) -> :widget
      Map.get(source, :sensitive?) == true -> :password
      many_to_many(source, form) -> :many_to_many
      uuid_list_argument?(source) -> :text
      match?(%BelongsTo{}, source) -> :belongs_to
      EnumOptions.kind(source) in [:single, :array] -> :choice
      true -> typed_kind(source, form)
    end
  end

  @datetimes [Ash.Type.DateTime, Ash.Type.UtcDatetimeUsec, Ash.Type.UtcDatetime]

  defp typed_kind(%{type: type} = source, form) do
    cond do
      type == {:array, AshQuick.AshTypes.Attachment} -> :attachments
      type == AshQuick.AshTypes.Attachment -> :attachment
      type in @datetimes -> :datetime
      form.form_keys[source.name][:type] in [:list, :single] -> :nested
      type == AshQuick.AshTypes.Text -> :long_text
      type == Ash.Type.Boolean -> :boolean
      true -> plain_kind(source)
    end
  end

  defp uuid_list_argument?(%Ash.Resource.Actions.Argument{type: {:array, type}}),
    do: type in [Ash.Type.UUID, Ash.Type.UUIDv7]

  defp uuid_list_argument?(_source), do: false

  defp plain_kind(source) do
    case AshQuick.LiveView.FormInputs.attrs(source, nil)[:type] do
      "date" -> :date
      "time" -> :time
      "datetime-local" -> :naive_datetime
      _ -> if AshQuick.LiveView.FormInputs.number_kind(source), do: :number, else: :text
    end
  end
end
