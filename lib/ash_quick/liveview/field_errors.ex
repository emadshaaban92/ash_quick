defmodule AshQuick.LiveView.FieldErrors do
  @moduledoc """
  Decides which errors of a form field to show, and when.

  A field's errors show once the person has used the input, or once the
  form has been submitted. `Phoenix.Component.used_input?/1` alone misses
  the second case when a field is not in the params of a refused save. A
  list of sub-forms with no rows posts nothing under its name, and an
  attachment with nothing picked is left out on purpose. Such a field looks
  untouched, so the error that failed the save would never show.

  These functions are not in `AshQuick.Components`, because every QuickView
  imports that module, and a public function there could clash with a host
  function of the same name.
  """

  use Phoenix.Component

  alias Phoenix.HTML.FormField

  @doc """
  The errors to show beside `field`, translated with
  `AshQuick.Components.translate_error/1`, or `[]` while the field is not
  used and the form is not submitted.

  `used?` says whether the input was used. Pass it for a widget whose
  posted value says more than `used_input?/1` can (the blank hidden input
  of an attachment does not count as use). `for_field/1` uses
  `used_input?/1`.
  """
  def for_field(%FormField{} = field),
    do: for_field(field, Phoenix.Component.used_input?(field))

  def for_field(%FormField{} = field, used?) do
    if used? or submitted?(field.form),
      do: Enum.map(field.errors, &AshQuick.Components.translate_error/1),
      else: []
  end

  @doc """
  `for_field/2` for an attachment, whose value is posted from a hidden
  input.

  LiveView never marks a hidden input as unused. So a blank one posts `""`
  with every change event, and `used_input?/1` would count it as used. The
  error would then show on the first keystroke anywhere in the form. So
  only a field that holds something the person put there counts as used.
  A list emptied with its ✕ (`[]`) counts too.
  """
  def for_hidden_input(%FormField{form: form, field: name} = field) do
    used? =
      Phoenix.Component.used_input?(field) and
        Map.get(form.params, to_string(name)) not in [nil, ""]

    for_field(field, used?)
  end

  @doc """
  `for_field/2` for a picker: AshQuick's own picker, or a host widget built
  on LiveSelect. The widget must also render `used_marker/1` for the field.

  Its value is posted from a hidden input. A cleared select posts the same
  blank as one that was never touched, so the value cannot say whether it
  was used. The change event can: the picker sends it from the field's own
  hidden input, so its `_target` names the field. The form marks that field
  in its params (`mark_used/2`), and `used_marker/1` keeps the mark on the
  page. Every later post has the mark, and so does the post that recovers
  the form after a reconnect. A field that is only posted along with
  another input's change is not marked, however long it has held a value.
  """
  def for_select(%FormField{form: form, field: name} = field),
    do: for_field(field, Map.has_key?(form.params, used_key(name)))

  @doc """
  Marks as used the field that the `_target` of the change event names, in
  the form params the event posted (`params["form"]` for a QuickView).

  Some inputs send the event from another input, and each of these marks
  `<name>`: a multi-select emptied of its last pick sends it from its
  `<name>_empty_selection` input, and
  `AshQuick.Components.zoned_datetime_input/1` from its `<name>__local` and
  `<name>__zone` inputs. Anything else, such as a target that is in no
  posted form, changes nothing.
  """
  def mark_used(params, [_form_name | path]) when is_map(params) do
    case Enum.split(path, -1) do
      {parents, [name]} when is_binary(name) and name != "" ->
        put_used(params, parents, used_key(field_of(name)))

      _no_field ->
        params
    end
  end

  def mark_used(params, _target), do: params

  @input_suffixes ["_empty_selection", "__local", "__zone"]

  defp field_of(name) do
    Enum.find_value(@input_suffixes, name, fn suffix ->
      if String.ends_with?(name, suffix), do: String.replace_suffix(name, suffix, "")
    end)
  end

  defp put_used(params, [], key), do: Map.put(params, key, "true")

  defp put_used(params, [parent | rest], key) do
    case params do
      %{^parent => %{} = nested} -> Map.put(params, parent, put_used(nested, rest, key))
      _not_posted -> params
    end
  end

  @doc """
  The hidden input that keeps the used mark of `field` on the page. A
  widget that reads its errors with `for_select/1` must render it. It
  renders nothing until the field is marked.
  """
  def used_marker(%{field: %FormField{form: form, field: name}} = assigns) do
    assigns =
      Phoenix.Component.assign(assigns,
        name: Phoenix.HTML.Form.input_name(form, used_key(name)),
        used?: Map.has_key?(form.params, used_key(name))
      )

    ~H"""
    <input :if={@used?} type="hidden" name={@name} value="true" />
    """
  end

  defp used_key(name), do: "_used_#{name}"

  # An `AshPhoenix.Form` marks itself and every sub-form submitted on the first
  # submit, so a nested field sees it too.
  defp submitted?(%Phoenix.HTML.Form{source: %AshPhoenix.Form{submitted_once?: true}}), do: true
  defp submitted?(_form), do: false
end
