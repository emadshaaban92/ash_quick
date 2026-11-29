defmodule AshQuick.Labels do
  @moduledoc """
  The labels AshQuick draws, in the reader's language.

  Every label starts in English. It can be a humanized field, action or
  value name, a resource's own `labels` (see `AshQuick`), a `label:`
  option, an enum's own label, or a nav entry or group.

  Many labels are fixed when a QuickView or a nav compiles. So each label
  is translated when it is drawn, on the process that renders, where the
  reader's locale is set. The English label is the msgid. It is looked up
  like AshQuick's own strings: in the `ash_quick` domain of the host's
  `:gettext` backend (see `AshQuick.Gettext`). With no backend, or no
  translation, the label is drawn as it is. `mix ash_quick.gen.gettext`
  lists the labels a host's pages draw.

  A label of a resource is first looked up under the resource's context
  (`context/2`): `msgctxt "loan"` for a field, action or argument, and
  `"loan.status"` for a value. Then it is looked up without a context. So
  a language in which a word changes with the noun it describes can
  translate one label differently where it needs to.

  A custom template that draws a resource's fields, actions or values
  should call these functions with the resource. Then it reads like the
  pages around it: a label the resource declares is drawn in place of the
  humanized name, and `value/3` labels a value as the pages do.
  """

  alias AshQuick.Labels.Catalogue
  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.QuickField
  alias AshQuick.LiveView.Utils

  @doc """
  `label` in the reader's language.

  With a `context` (`context/2`), the translation of `label` under that
  `msgctxt` is used. Where the catalogue has none, the translation without
  a context is used. So a language in which a word changes with the noun it
  describes can translate "Cancelled" one way for a loan and another way
  for an approval, and every other label needs no context.

  A label with neither translation reaches the backend's
  `handle_missing_translation/5` with its context, and is emitted as
  `[:ash_quick, :translation, :missing]` (see `AshQuick.Telemetry`).

  Anything that is not a string is drawn as it is: `nil`, or markup in a
  `label:` option.
  """
  def translate(label, context \\ nil)

  def translate(label, context) when is_binary(label) do
    case AshQuick.Config.gettext() do
      nil -> label
      backend -> lookup(backend, Gettext.get_locale(backend), context, label)
    end
  end

  def translate(label, _context), do: label

  @doc """
  The `msgctxt` a label of `resource` is translated under. For a field,
  action or argument it is the resource's short name, such as `"loan"`. For
  a value of `field_name` it is the short name and the field's name, such
  as `"loan.status"`. It is `nil` without a resource.

  The short name is the resource's own (`resource do short_name ... end`).
  Two resources with the same short name share their contexts.
  """
  def context(resource, field_name \\ nil)

  def context(nil, _field_name), do: nil

  def context(%resource{}, field_name), do: context(resource, field_name)

  def context(resource, field_name) when is_atom(resource) do
    if Ash.Resource.Info.resource?(resource) do
      short_name = Ash.Resource.Info.short_name(resource)
      if field_name, do: "#{short_name}.#{field_name}", else: "#{short_name}"
    end
  end

  # Asks the host's backend directly. A label is plain text, so a `%{` in it is
  # drawn as written.
  defp lookup(backend, locale, context, label) do
    msgctxt = if context, do: msgctxt(backend, locale, context, label)

    answer =
      locale
      |> backend.lgettext("ash_quick", msgctxt, label, %{})
      |> AshQuick.Gettext.missed(backend, locale, "ash_quick", msgctxt, label, nil)

    case answer do
      {:missing_bindings, drawn, _bindings} -> drawn
      {_found_or_default, drawn} -> drawn
    end
  end

  # Which entry to ask for: the one with context when it is translated, the one
  # without when only that is, and the one with context when neither is.
  defp msgctxt(backend, locale, context, label) do
    case Catalogue.translated(backend, locale) do
      :unknown ->
        nil

      translated ->
        cond do
          MapSet.member?(translated, {context, label}) -> context
          MapSet.member?(translated, {nil, label}) -> nil
          true -> context
        end
    end
  end

  @doc """
  The translated label of the field, action or argument `name` of
  `resource`: the label the resource declares for it, or else its humanized
  name.

  Without a resource, it is the humanized name, translated.
  """
  def name(name, resource \\ nil),
    do: name |> english(resource) |> translate(context(resource))

  @doc """
  The translated label a `:fields` entry is drawn with, as a column, a
  details row, a filter or an export header. It is the entry's `label:`, or
  else the label `resource` declares for the field, or else the field's
  humanized name.

  A QuickView's own fields already have their label. So `resource` is read
  only for an entry as it is written under `:fields`. A relationship path
  gets the label of the field it reaches on the related resource:
  `[owner: :name]` gets the label of the owner's `:name`.
  """
  def field(field, resource \\ nil)

  def field(%QuickField{label: label, context: context}, _resource),
    do: translate(label, context)

  def field([field], resource) when is_atom(field), do: field(field, resource)
  def field(field, resource), do: field |> QuickField.normalize(resource) |> field()

  @doc """
  The translated label of `value`, a value of the field or action argument
  `field_name` of `resource`. It is the first of these that exists:

    * the label the resource declares for that value
      (`label :status, :paid_off, "Paid Off in Full"`)
    * its enum's label, when the field's type is an `Ash.Type.Enum`
    * its humanized name

  For a field the resource does not have, it is the humanized `value`. For
  `nil` it is `nil`.

      Labels.value(MyApp.Loan, :status, @record.status)
  """
  def value(resource, field_name, value)

  def value(_resource, _field_name, nil), do: nil

  def value(resource, field_name, value) do
    field = value_field(resource, field_name) || %{name: field_name, type: nil}
    EnumOptions.label(field, value, resource)
  end

  # A value belongs to a field, or to an argument of one of the actions.
  defp value_field(resource, name) do
    if Ash.Resource.Info.resource?(resource) do
      Ash.Resource.Info.field(resource, name) ||
        resource
        |> Ash.Resource.Info.actions()
        |> Enum.find_value(fn action -> Enum.find(action.arguments, &(&1.name == name)) end)
    end
  end

  @doc """
  The help text drawn under the form input of `field`, in the reader's
  language. `field` is an attribute, action argument or relationship of
  `resource`, and `action` is the form's action or its name.

  It is the `help` the resource declares for the field on that action
  (`help :plate_number, "…", action: :inspect`), or else the one it
  declares for every form (`help :price, "Before tax"`). It is translated
  under the resource's context. It is `nil` when the resource declares
  none. A field's Ash `description` is never used as help.

  Without an action, only an entry declared for every form is read.

  For a `belongs_to` relationship, the entries under its own name are read
  first, and then those of its source attribute.

      Labels.help(Ash.Resource.Info.attribute(MyApp.Product, :price), MyApp.Product, :create)
  """
  def help(field, resource, action \\ nil) do
    case english_help(field, resource, action) do
      nil -> nil
      text -> translate(text, context(resource))
    end
  end

  @doc false
  # The English help text of `field` on `resource`'s `action` form, or nil. This
  # is the msgid.
  def english_help(field, resource, action \\ nil) do
    declared = declared_help(resource)
    names = Enum.map(help_fields(field, resource), & &1.name)

    [action_name(action), nil]
    |> Enum.uniq()
    |> Enum.find_value(fn action -> Enum.find_value(names, &declared[{&1, action}]) end)
  end

  defp action_name(%{name: name}), do: name
  defp action_name(name) when is_atom(name), do: name

  # A relationship is drawn in place of its source attribute, so help for either
  # one applies.
  defp help_fields(%Ash.Resource.Relationships.BelongsTo{} = relationship, resource) do
    attribute =
      Ash.Resource.Info.resource?(resource) &&
        Ash.Resource.Info.attribute(resource, relationship.source_attribute)

    Enum.reject([relationship, attribute], &(&1 in [nil, false]))
  end

  defp help_fields(field, _resource), do: [field]

  defp declared_help(nil), do: %{}
  defp declared_help(%resource{}), do: declared_help(resource)

  defp declared_help(resource) when is_atom(resource) do
    if Ash.Resource.Info.resource?(resource),
      do: Spark.Dsl.Extension.get_persisted(resource, :ash_quick_help, %{}),
      else: %{}
  end

  @doc false
  # The English label of `name` on `resource`. This is the msgid.
  def english(name, resource \\ nil) do
    declared(resource, name) || Utils.humanize(name)
  end

  @doc false
  # The label `resource` declares under `key`: a name, or `{name, value}`.
  def declared(nil, _key), do: nil
  def declared(%resource{}, key), do: declared(resource, key)

  def declared(resource, key) when is_atom(resource) do
    if Ash.Resource.Info.resource?(resource) do
      resource |> Spark.Dsl.Extension.get_persisted(:ash_quick_labels, %{}) |> Map.get(key)
    end
  end
end
