defmodule AshQuick.LiveView.AttachmentKeys do
  @moduledoc false
  # The attachment keys a form accepts from a post: the ones it issued when it
  # was built and the ones this page minted for an upload, each tied to its
  # top-level field.
  require Logger
  import Phoenix.Component, only: [assign: 2]
  alias AshQuick.LiveView.FormParams
  alias AshQuick.LiveView.SubForms
  alias AshQuick.LiveView.FormUploads
  alias AshQuick.Storage

  # Records the attachment keys this form accepts, per top-level field. They are
  # read from the form itself, not the page's `record` assign, which can be
  # stale after a patch. That covers the record's own values, values the
  # action's changes set, and every sub-form under the field. Keys are tied to a
  # field so one cannot be moved from a field the actor cannot see into one it
  # can.
  #
  # Keys this page mints for an upload are kept apart in
  # `ash_quick_minted_attachment_keys` (`mint_attachment_key/3`). A new form
  # starts with none, so a key uploaded for one record is not accepted for the
  # next. The same goes for single attachments the ✕ emptied
  # (`kept_attachment/4`).
  @doc false
  def assign_issued_attachment_keys(socket) do
    socket
    |> assign(
      ash_quick_issued_attachment_keys: attachment_keys_by_field(socket.assigns.form, true)
    )
    |> assign(ash_quick_minted_attachment_keys: %{})
    |> FormUploads.clear_upload_names()
    |> assign(ash_quick_cleared_attachments: MapSet.new())
  end

  # Every attachment key a form holds, by top-level field. `with_data?` adds
  # what the forms' records already store.
  defp attachment_keys_by_field(form, with_data?) do
    own =
      form
      |> form_values(with_data?)
      |> Enum.map(fn {field, value} -> {field, MapSet.new(Storage.keys_in(value))} end)

    nested =
      for {field, forms} <- form.forms, do: {field, subtree_attachment_keys(forms, with_data?)}

    Enum.reduce(own ++ nested, %{}, fn {field, keys}, acc ->
      Map.update(acc, field, keys, &MapSet.union(&1, keys))
    end)
  end

  defp subtree_attachment_keys(forms, with_data?) do
    forms
    |> List.wrap()
    |> Enum.map(&attachment_keys_by_field(&1, with_data?))
    |> Enum.flat_map(&Map.values/1)
    |> Enum.reduce(MapSet.new(), &MapSet.union/2)
  end

  defp form_values(form, with_data?) do
    stored = if with_data?, do: record_values(form.data), else: []
    source = form.source

    stored ++
      Enum.to_list(Map.get(source, :attributes, %{})) ++
      Enum.to_list(Map.get(source, :arguments, %{}))
  end

  defp record_values(%resource{} = record) do
    if Ash.Resource.Info.resource?(resource) do
      resource
      |> Ash.Resource.Info.attributes()
      |> Enum.map(&{&1.name, Map.get(record, &1.name)})
    else
      []
    end
  end

  defp record_values(_no_record), do: []

  # A minted key is tied to the top-level field of its upload, read from the
  # upload's name (`upload_name/3`).
  @doc false
  def mint_attachment_key(%Phoenix.LiveView.Socket{} = socket, key, upload_name) do
    minted = Map.get(socket.assigns, :ash_quick_minted_attachment_keys, %{})
    field = upload_field(socket.assigns[:form], upload_name)
    assign(socket, ash_quick_minted_attachment_keys: Map.put(minted, key, field))
  end

  # Outside a LiveView there is no form to record the key on.
  def mint_attachment_key(socket, _key, _upload_name), do: socket

  defp upload_field(%{name: root}, upload_name) when is_binary(root) do
    prefix = root <> "["

    with ^prefix <> rest <- to_string(upload_name),
         [field, _rest] <- String.split(rest, "]", parts: 2) do
      field
    else
      _not_a_form_upload -> nil
    end
  end

  defp upload_field(_no_form, _upload_name), do: nil

  # A post names attachments by value, and a hand-made post can name any key,
  # such as another record's private object, which the page would then sign a
  # URL for. So a post may only name keys this form issued
  # (`assign_issued_attachment_keys/1`).
  #
  # The validated form is checked, not the post, because a cast can change the
  # posted text. A field holding a key that was not issued for it goes back to
  # the value the form held, and the post is validated again. A key that an
  # action's change adds during `validate` is refused the same way.
  #
  # Returns the params to continue with and the form validated with them, or
  # `:refused` when even that holds such a key.
  @doc false
  def validate_issued(form, params, socket) do
    validated = SubForms.validate(form, params)

    case unissued_fields(validated, socket) do
      [] ->
        {params, validated}

      fields ->
        # Only field names are logged, never the keys.
        Logger.warning(fn ->
          "form post on #{inspect(form.resource)}.#{form.action} named attachment keys " <>
            "the form did not issue, dropped from: #{Enum.join(fields, ", ")}"
        end)

        params = restore_held_params(params, form, fields)
        validated = SubForms.validate(form, params)

        if unissued_fields(validated, socket) == [],
          do: {params, validated},
          else: :refused
    end
  end

  # A minted key is accepted only in the field it was uploaded for, among the
  # fields the action takes as input. A field the action does not take can only
  # get a value from a change (`add_images` folding `:new_images` into
  # `:images`), so a minted key is accepted there. This is only safe while that
  # change folds from an attachment field.
  #
  # The binding is per top-level field. Inside one sub-form a key can still move
  # between two attachment fields.
  defp unissued_fields(form, socket) do
    issued = Map.get(socket.assigns, :ash_quick_issued_attachment_keys, %{})
    minted = Map.get(socket.assigns, :ash_quick_minted_attachment_keys, %{})
    inputs = action_inputs(form.source)

    for {field, keys} <- attachment_keys_by_field(form, false),
        name = to_string(field),
        allowed =
          minted
          |> Enum.filter(fn {_key, minted_for} ->
            minted_for == name or not input?(inputs, name)
          end)
          |> MapSet.new(&elem(&1, 0))
          |> MapSet.union(Map.get(issued, field, MapSet.new())),
        not MapSet.subset?(keys, allowed),
        do: field
  end

  defp action_inputs(%{action: %{} = action}) do
    accepted = Map.get(action, :accept, []) || []
    arguments = action |> Map.get(:arguments, []) |> Enum.map(& &1.name)
    Enum.map(accepted ++ arguments, &to_string/1)
  end

  # No action to read inputs from, so every field counts as input.
  defp action_inputs(_source), do: :all

  defp input?(:all, _name), do: true
  defp input?(inputs, name), do: name in inputs

  # Each field goes back to its last accepted params, or to nothing when it has
  # none, so the record's own value stays. An embed left out of the params would
  # be cleared, so it is carried over from the changeset.
  defp restore_held_params(params, form, fields) do
    keys = Enum.map(fields, &to_string/1)

    params
    |> Map.drop(keys)
    |> Map.merge(Map.take(form.raw_params || %{}, keys))
    |> FormParams.carry_embedded_params(form)
  end
end
