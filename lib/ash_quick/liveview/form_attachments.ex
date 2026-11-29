defmodule AshQuick.LiveView.FormAttachments do
  @moduledoc false
  # The attachment values of a form: what an upload adds, what a ✕ removes, what
  # each round trip carries, the entries a save stores, and the objects a saved
  # record references.
  require Logger

  import Phoenix.LiveView,
    only: [put_flash: 3, clear_flash: 1, clear_flash: 2, consume_uploaded_entry: 3]

  import Phoenix.Component, only: [assign: 2]
  alias Ash.Resource.Actions.Argument
  alias AshQuick.LiveView.AttachmentKeys
  alias AshQuick.LiveView.SubForms
  alias AshQuick.LiveView.AttachmentUpload
  alias AshQuick.LiveView.FormParams
  alias AshQuick.LiveView.FormStateFlow
  alias AshQuick.LiveView.FormUploads
  alias AshQuick.LiveView.Utils
  alias AshQuick.Storage

  @doc false
  def consume_completed_upload(socket, upload_name, field, constraints) do
    entries = valid_entries(socket, upload_name)

    if entries != [] and Enum.all?(entries, & &1.done?) do
      {values, failed} = consume_attachment_entries(socket, upload_name, constraints)

      # A socket upload's key is made here, so this is where the form records
      # it.
      values
      |> Enum.reduce(socket, &AttachmentKeys.mint_attachment_key(&2, &1["key"], upload_name))
      |> put_uploaded_values(field, values)
      |> flash_refused_upload(failed)
    else
      socket
    end
  end

  defp put_uploaded_values(socket, _field, []), do: socket

  defp put_uploaded_values(socket, field, values) do
    form = socket.assigns.form
    held = if held_attachments?(field), do: held_attachments(form, field)

    put_field_value(socket, field, fold_uploaded_values(field, held, values))
  end

  # Validates the form with `value` as the field's params, keeping everything
  # else.
  @doc false
  def put_field_value(socket, field, value) do
    form = socket.assigns.form
    key = field.name |> to_string()
    raw_params = form.raw_params || %{}

    # The caller already folded the field's old params into `value`.
    carried = raw_params |> Map.delete(key) |> FormParams.carry_embedded_params(form)

    params = Map.put(carried, key, value)

    form =
      form
      |> SubForms.validate(params)
      |> FormParams.prefill_changed_embedded_forms(reseed_params(params, field))

    # New sub-forms can appear here (one per image of an embedded array), and
    # each needs its upload registered.
    socket
    |> assign(form: form)
    |> FormStateFlow.store(:validate)
    |> FormUploads.allow_image_upload(form)
  end

  # The params the embeds' re-seed validates with. An attribute keeps the value
  # just put. An argument is removed: a change has already folded it into an
  # embed, and keeping it would fold it twice.
  defp reseed_params(params, %Argument{name: name}), do: Map.delete(params, to_string(name))
  defp reseed_params(params, _attribute), do: params

  # How this batch joins what the field already holds:
  #
  #   - A single-valued field takes the new file.
  #   - An argument the action folds elsewhere (`add_images` into `:images`)
  #     takes only this batch. Carrying older params would attach them twice.
  #   - An array attribute appends this batch to `held_attachments/2`, so
  #     picking twice is the same as picking both at once.
  defp fold_uploaded_values(%{type: AshQuick.AshTypes.Attachment}, _held, [value | _]), do: value

  defp fold_uploaded_values(%Argument{}, _held, values), do: values

  defp fold_uploaded_values(_attribute, held, values) when is_list(held), do: held ++ values

  defp fold_uploaded_values(_attribute, _nothing_held, values), do: values

  # Nothing on the page posts an array of attachments back, so the form's own
  # params are the only record of them. They are added to every round trip.
  #
  # For an attribute, the held list is the value and anything the browser posted
  # under its name is dropped: a posted key could be another record's private
  # object, which the details page would then sign a URL for. `[]` is carried
  # too, because it means every file was removed.
  #
  # An argument carries only a non-empty batch and never overrides the params. A
  # field the action folds elsewhere is dropped from the params as it is folded,
  # and must not be applied a second time here.
  @doc false
  def carry_uploaded_attachments(params, form) do
    raw_params = form.raw_params || %{}

    Utils.form_fields(form)
    |> Enum.filter(&(&1.type == {:array, AshQuick.AshTypes.Attachment}))
    |> Enum.reduce(params, fn field, updated_params ->
      key = field.name |> to_string()

      case {held_attachments?(field), raw_params} do
        {true, %{^key => held}} -> Map.put(updated_params, key, held)
        {true, _nothing_held} -> Map.delete(updated_params, key)
        {false, %{^key => [_ | _] = held}} -> Map.put_new(updated_params, key, held)
        {false, _nothing_held} -> updated_params
      end
    end)
  end

  # Only an array attribute of attachments is held on the server. A single
  # attachment uses a hidden input, and an argument is folded by the action:
  # filling one from the record would attach every stored file twice.
  @doc false
  def held_attachments?(%Ash.Resource.Attribute{type: {:array, AshQuick.AshTypes.Attachment}}),
    do: true

  def held_attachments?(_field), do: false

  @doc false
  def clearable_attachment_field(form, name) do
    Utils.form_fields(form)
    |> Enum.find(
      &(&1.type == AshQuick.AshTypes.Attachment and &1.allow_nil? and to_string(&1.name) == name)
    )
  end

  @doc false
  def held_attachments_field(form, name) do
    Utils.form_fields(form)
    |> Enum.find(&(held_attachments?(&1) and to_string(&1.name) == name))
  end

  # What an array attribute of attachments holds now: the form's params once
  # they have the key (`[]` included), else the record's own list. A create form
  # has none.
  def held_attachments(form, field) do
    key = field.name |> to_string()

    case form.raw_params do
      %{^key => held} -> held
      _nothing_held_yet -> stored_attachments(form.data, field.name)
    end
  end

  defp stored_attachments(nil, _field_name), do: nil

  defp stored_attachments(record, field_name) do
    record |> Map.get(field_name) |> List.wrap() |> Enum.map(&attachment_to_params/1)
  end

  # The same shape an upload is consumed into.
  defp attachment_to_params(%AshQuick.AshTypes.Attachment.Value{} = value) do
    %{
      "key" => value.key,
      "file_type" => value.file_type && to_string(value.file_type),
      "original_filename" => value.original_filename,
      "byte_size" => value.byte_size
    }
  end

  # A refused root upload leaves nothing in the field, so the flash is its only
  # trace. It stays until the person picks again, cancels an entry or removes a
  # file.
  defp flash_refused_upload(socket, 0), do: clear_refusal(socket)
  defp flash_refused_upload(socket, failed), do: flash_failed_uploads(socket, failed)

  # An edit to the form clears the flash, except a refused upload's.
  @doc false
  def clear_form_flash(socket) do
    if refusal_flashed?(socket),
      do: socket |> clear_flash() |> flash_failed_uploads(1),
      else: clear_flash(socket)
  end

  # A successful pick clears the refusal flash only.
  defp clear_refusal(socket) do
    if refusal_flashed?(socket), do: clear_flash(socket, :error), else: socket
  end

  defp refusal_flashed?(socket),
    do:
      Phoenix.Flash.get(socket.assigns.flash, :error) ==
        AttachmentUpload.upload_error_message(:not_stored)

  @doc false
  def flash_failed_uploads(socket, 0), do: socket

  def flash_failed_uploads(socket, _failed),
    do: put_flash(socket, :error, AttachmentUpload.upload_error_message(:not_stored))

  # Uploads the files of a list's sub-forms. Sub-forms are paired with their
  # posted params by position (`form[images][0]`, `[1]`, ...). `_persistent_id`
  # cannot be used: after a removal the ids no longer count from zero, but the
  # posted indexes do.
  #
  # A position the post does not name is left alone.
  #
  # Every clause returns the params with how many entries the store refused and
  # the keys it stored.
  @no_uploads {0, []}

  @doc false
  def upload_images(params, socket, forms) when is_list(forms) and is_map(params) do
    forms
    |> Enum.with_index()
    |> Enum.reduce({params, @no_uploads}, fn {form, position}, {updated_params, tally} ->
      key = position |> to_string()

      case updated_params do
        %{^key => posted} when is_map(posted) ->
          {nested, nested_tally} = upload_images(posted, socket, form)
          {Map.put(updated_params, key, nested), add_tally(tally, nested_tally)}

        _nothing_to_fold_into ->
          {updated_params, tally}
      end
    end)
  end

  # A list carried from the changeset (`carry_embedded_params/2`), by position.
  def upload_images(params, socket, forms) when is_list(forms) and is_list(params) do
    params
    |> Enum.with_index()
    |> Map.new(fn {posted, position} -> {to_string(position), posted} end)
    |> upload_images(socket, forms)
  end

  def upload_images(params, socket, form) when is_map(params) do
    Utils.form_fields(form)
    |> Enum.reduce({params, @no_uploads}, fn field, {updated_params, tally} ->
      {updated_params, field_tally} = maybe_upload_image(field, updated_params, socket, form)
      {updated_params, add_tally(tally, field_tally)}
    end)
  end

  # Not a row's params.
  def upload_images(params, _socket, _form), do: {params, @no_uploads}

  defp add_tally({refused, keys}, {more_refused, more_keys}),
    do: {refused + more_refused, more_keys ++ keys}

  defp maybe_upload_image(%{type: field_type} = field, params, socket, form)
       when field_type in [
              AshQuick.AshTypes.Attachment,
              {:array, AshQuick.AshTypes.Attachment}
            ] do
    if FormStateFlow.takes_upload?(socket, form, field),
      do: upload_image(field, params, socket, form),
      else: {params, @no_uploads}
  end

  defp maybe_upload_image(%{name: field_name} = field, params, socket, form)
       when is_map_key(form.forms, field_name) do
    if FormStateFlow.takes_upload?(socket, form, field),
      do: upload_nested_images(field_name, params, socket, form),
      else: {params, @no_uploads}
  end

  defp maybe_upload_image(_field, params, _socket, _form), do: {params, @no_uploads}

  # A sub-form field the post does not name has no rows.
  defp upload_nested_images(field_name, params, socket, form) do
    case Map.get(params, to_string(field_name)) do
      nil -> {params, @no_uploads}
      _posted -> upload_posted_nested_images(field_name, params, socket, form)
    end
  end

  defp upload_posted_nested_images(field_name, params, socket, form) do
    nested_form = form.forms[field_name]

    {nested_params, tally} =
      Map.get(params, field_name |> to_string())
      |> upload_images(socket, nested_form)

    {Map.put(params, field_name |> to_string(), nested_params), tally}
  end

  defp upload_image(field, params, socket, form) do
    constraints = AttachmentUpload.attachment_constraints(field)
    upload_name = FormUploads.upload_name(socket.assigns, form, field)
    params = drop_blank_attachment_param(params, field)

    {uploaded_values, refused} = consume_attachment_entries(socket, upload_name, constraints)

    params =
      case {field.type, uploaded_values, form.data} do
        {_, [], nil} ->
          params

        {_, [], data} ->
          put_stored_attachment(params, field, data, socket, form)

        {AshQuick.AshTypes.Attachment, [value], _} ->
          params |> Map.put(field.name |> to_string(), value)

        {{:array, AshQuick.AshTypes.Attachment}, values, _} ->
          params
          |> Map.put(field.name |> to_string(), saved_before(field, params, form) ++ values)
      end

    {params, {refused, Enum.map(uploaded_values, &{&1["key"], upload_name})}}
  end

  # A save without a new upload keeps the record's attachment, but only for the
  # record's own attribute or a single argument that stands for it
  # (`Utils.mirrors_attachment_attribute?/2`).
  defp put_stored_attachment(params, %Ash.Resource.Attribute{} = field, data, socket, form),
    do: Map.put_new(params, field.name |> to_string(), kept_attachment(field, data, socket, form))

  defp put_stored_attachment(params, argument, data, socket, form) do
    if Utils.mirrors_attachment_attribute?(form.resource, argument),
      do:
        put_stored_attachment(
          params,
          Ash.Resource.Info.attribute(form.resource, argument.name),
          data,
          socket,
          form
        ),
      else: params
  end

  # What newly saved entries are appended to: for an array attribute the list in
  # the params, or the record's. An argument starts from nothing.
  defp saved_before(field, params, form) do
    key = field.name |> to_string()

    case {held_attachments?(field), params} do
      {true, %{^key => held}} when is_list(held) -> held
      {true, _nothing_held} -> stored_attachments(form.data, field.name) || []
      {false, _argument} -> []
    end
  end

  # The attachment params for every uploaded entry, in the order the files were
  # picked. The first image is the featured one.
  #
  # A refused entry never finishes, so it is skipped and keeps its error on the
  # page. `consume_uploaded_entry/3` would raise on it.
  #
  # Returns the params and how many entries could not be stored. Only a socket
  # upload can fail here.
  defp consume_attachment_entries(socket, upload_name, constraints) do
    socket
    |> valid_entries(upload_name)
    |> Enum.map(fn entry ->
      consume_uploaded_entry(
        socket,
        entry,
        &consume_attachment_entry(&1, entry, socket, constraints)
      )
    end)
    |> Enum.split_with(&(&1 != :not_stored))
    |> then(fn {values, failed} -> {values, length(failed)} end)
  end

  defp consume_attachment_entry(meta, entry, socket, constraints) do
    key =
      AttachmentUpload.build_attachment_key(
        entry,
        socket,
        Keyword.fetch!(constraints, :visibility)
      )

    case store_socket_upload(meta, key, entry, socket, constraints) do
      :ok -> {:ok, attachment_params(key, entry)}
      :error -> {:ok, :not_stored}
    end
  end

  # A failed presign leaves its entry `valid?` but with an upload error. A row
  # with no upload yet has no entries.
  defp valid_entries(socket, upload_name) do
    case socket.assigns.uploads[upload_name] do
      nil ->
        []

      conf ->
        Enum.filter(
          conf.entries,
          &(&1.valid? and Phoenix.Component.upload_errors(conf, &1) == [])
        )
    end
  end

  defp attachment_params(key, entry) do
    file_type = AttachmentUpload.infer_attachment_file_type(entry.client_name)

    %{
      "key" => key,
      "file_type" => file_type && to_string(file_type),
      "original_filename" => entry.client_name,
      "byte_size" => entry.client_size
    }
  end

  # An external upload is already stored. It is recognised by the `:uploader`
  # key AshQuick puts in its meta (`presign_attachment_upload/3`).
  defp store_socket_upload(%{uploader: _external}, _serving_key, _entry, _socket, _constraints),
    do: :ok

  # A socket upload is a temporary file, so it is stored now. `put_file/3` runs
  # in the LiveView process.
  defp store_socket_upload(%{path: path}, serving_key, entry, socket, constraints) do
    # The upload's `:validator` already accepted the name.
    media_type = AttachmentUpload.accepted_media_type(entry, constraints)

    with {:ok, write_key} <-
           Storage.object_arriving(
             serving_key,
             AttachmentUpload.arriving_opts(entry, socket, constraints, media_type)
           ),
         :ok <- Storage.put_file(write_key, path, content_type: media_type) do
      :ok
    else
      {:error, reason} ->
        Logger.error("upload of #{serving_key} was not stored: #{inspect(reason)}")
        :error
    end
  end

  # A blank single attachment on an update keeps the record's own, unless the ✕
  # emptied it. The hidden input posts blank in both cases, so the ✕ is
  # remembered.
  defp kept_attachment(field, data, socket, form) do
    cleared = Map.get(socket.assigns, :ash_quick_cleared_attachments, MapSet.new())

    if field.type == AshQuick.AshTypes.Attachment and not String.contains?(form.name, "[") and
         MapSet.member?(cleared, field.name),
       do: nil,
       else: Map.get(data, field.name)
  end

  # An empty hidden input posts `""`, which does not cast. The key is dropped so
  # the code below decides the value.
  defp drop_blank_attachment_param(params, field) do
    key = field.name |> to_string()

    case Map.get(params, key) do
      blank when blank in [nil, ""] -> Map.delete(params, key)
      _present -> params
    end
  end

  # References the objects of the saved record. Keys are read from the record,
  # which covers old and new ones.
  #
  # Runs inside the save, so a host that cannot accept the objects fails the
  # save.
  #
  # The scope is passed so the host knows who saved.
  @doc false
  def reference_attachments(%Ash.Changeset{} = changeset, scope) do
    Ash.Changeset.after_action(changeset, fn _changeset, record ->
      record
      |> attachment_keys()
      |> Storage.object_referenced(record.__struct__, Map.get(record, :id), scope: scope)
      |> case do
        :ok -> {:ok, record}
        {:error, error} -> {:error, error}
      end
    end)
  end

  # Not a changeset, so there are no attachments to reference.
  def reference_attachments(source, _scope), do: source

  defp attachment_keys(record), do: Storage.attachment_keys(record)
end
