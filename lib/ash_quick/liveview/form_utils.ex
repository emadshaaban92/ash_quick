defmodule AshQuick.LiveView.FormUtils do
  @moduledoc false
  # An action form on the page: building it from the URL, its events, the save
  # and where the page goes next. Helpers: `FormParams` shapes the params,
  # `FormSaveErrors` words a failed save, `FormUploads` and `FormAttachments`
  # handle files, `AttachmentKeys` checks posted keys, and `AttachmentUpload`
  # signs and names uploads.
  require Ash.Query
  require Logger
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 2]
  use Gettext, backend: AshQuick.Gettext
  alias AshQuick.Labels
  alias AshQuick.LiveView.ActionErrors
  alias AshQuick.LiveView.SubForms
  alias AshQuick.LiveView.AttachmentKeys
  alias AshQuick.LiveView.AttachmentUpload
  alias AshQuick.LiveView.FieldErrors
  alias AshQuick.LiveView.FormAttachments
  alias AshQuick.LiveView.FormParams
  alias AshQuick.LiveView.FormSaveErrors
  alias AshQuick.LiveView.FormStateFlow
  alias AshQuick.LiveView.FormUploads
  alias AshQuick.LiveView.DownloadUtils
  alias AshQuick.LiveView.PrintUtils
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.QuickView.Options
  alias AshQuick.LiveView.Components.FormView
  alias AshQuick.LiveView.DetailsUtils
  alias AshQuick.LiveView.ListUtils
  alias AshQuick.LiveView.Utils

  # Hosts call these here; `AshQuick.LiveView.AttachmentUpload` documents them.
  @doc false
  defdelegate presign_attachment_upload(entry, socket, constraints), to: AttachmentUpload
  @doc false
  defdelegate upload_error_message(error), to: AttachmentUpload
  @doc false
  defdelegate safe_filename(name), to: AttachmentUpload

  def do_handle_params(
        socket,
        %URLParams{} = params,
        %{type: action_type, name: action_name} = _action,
        %Options{} = options
      )
      when action_type in [:create, :update, :destroy] do
    socket
    |> detach_hook(:quick_view_events_hook, :handle_event)
    |> attach_hook(:quick_view_events_hook, :handle_event, fn
      event, params, socket -> handle_form_events(event, params, socket, options)
    end)
    |> detach_hook(:quick_view_async_hooks, :handle_async)
    |> attach_hook(:quick_view_async_hooks, :handle_async, fn
      _name, _result, socket -> {:cont, socket}
    end)
    |> set_title(action_name, options)
    |> set_record!(action_type, action_name, params, options)
    |> set_form(action_type, options)
    |> FormStateFlow.store(:build)
    |> then(&FormUploads.allow_image_upload(&1, &1.assigns.form))
    |> then(&assign(&1, ash_quick_refusal: FormView.refusal(&1.assigns)))
  end

  defp set_title(socket, action_name, %{resource: resource}) do
    resource_name = Ash.Resource.Info.short_name(resource)

    title =
      gettext("[%{resource}] %{action}",
        resource: Labels.name(resource_name),
        action: Labels.name(action_name, resource)
      )

    socket |> assign(page_title: title)
  end

  defp set_record!(socket, :create, _action_name, _params, _options), do: socket

  defp set_record!(
         socket,
         action_type,
         action_name,
         %URLParams{id: id, read_args: read_args},
         options
       )
       when action_type in [:update, :destroy] do
    # A relationship is loaded whole. A picker shows its selected option from
    # this record, and `load_fields/3` loads the destination's display label
    # with it.
    action_fields =
      Utils.action_fields(options.resource, action_name)
      |> Enum.map(&Utils.argument_to_relationship(&1, options.resource, action_name))

    fields =
      action_fields
      |> Enum.map(fn
        %Ash.Resource.Attribute{name: name} -> name
        %Ash.Resource.Relationships.BelongsTo{name: name} -> name
        %Ash.Resource.Relationships.ManyToMany{name: name} -> name
        _ -> []
      end)
      # A confirmation names the record by its label.
      |> then(&[AshQuick.Info.display_label(options.resource) | &1])

    read = Ash.Resource.Info.action(options.resource, options.details_default_action)

    # The URL's read arguments can be those of the list the form was opened
    # from, and Ash refuses an input the action does not declare.
    read_args = Map.take(read_args, Enum.map(read.arguments, & &1.name))

    record =
      options.resource
      |> Ash.Query.for_read(read.name, read_args, scope: socket.assigns.scope)
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.load(options.load, strict?: true)
      |> Utils.load_fields(fields, strict?: true)
      |> then(&Ash.Query.load(&1, picked_hint_load(action_type, action_fields, &1.tenant)))
      |> Ash.Query.load(managed_load(action_type, options.resource, action_name))
      |> Ash.read_one()
      |> case do
        {:ok, record} -> record
        # The read refused its arguments. The details page shows not found
        # for the same URL.
        {:error, %Ash.Error.Invalid{}} -> nil
        {:error, error} -> raise error
      end

    socket |> assign(record: record)
  end

  # An update form's pickers show the hint of picked records. Merged, so the
  # strict load above is not narrowed.
  defp picked_hint_load(:update, action_fields, tenant) do
    for %struct{name: name, destination: destination} <- action_fields,
        struct in [
          Ash.Resource.Relationships.BelongsTo,
          Ash.Resource.Relationships.ManyToMany
        ],
        fields = Utils.hint_fields(destination, tenant),
        fields != [],
        do: {name, fields}
  end

  defp picked_hint_load(_action_type, _action_fields, _tenant), do: []

  # The related records an update form's sub-forms are built from. Unloaded, the
  # form would draw none, and a change that destroys rows it is not sent would
  # destroy them all. See `Utils.managed_loads/2`.
  defp managed_load(:update, resource, action), do: Utils.managed_loads(resource, action)
  defp managed_load(_action_type, _resource, _action), do: []

  defp set_form(socket, :create, _options) do
    %{resource: resource, ash_action: %{name: action}, scope: scope} = socket.assigns

    form =
      resource
      |> AshPhoenix.Form.for_create(
        action,
        [context: stage_context(AshQuick.form_build_stage())] ++
          build_opts(resource, action, [], scope)
      )
      |> prefill(socket)
      |> then(&add_nested_forms(&1, &1.form_keys))
      |> opened()

    socket |> assign(form: form) |> AttachmentKeys.assign_issued_attachment_keys()
  end

  # A record the actor may not read comes back as nil. No form is built, and
  # `FormView.form_view/1` shows the forbidden panel.
  defp set_form(%{assigns: %{record: nil}} = socket, action_type, _options)
       when action_type in [:update, :destroy] do
    socket |> assign(form: nil)
  end

  defp set_form(socket, :destroy, _options) do
    form =
      AshPhoenix.Form.for_destroy(socket.assigns.record, socket.assigns.ash_action.name,
        transform_params: &FormParams.transform_nested_params/3,
        transform_errors: &ActionErrors.renderable_vars/2,
        scope: socket.assigns.scope,
        context: stage_context(AshQuick.form_build_stage())
      )
      |> opened()

    socket |> assign(form: form) |> AttachmentKeys.assign_issued_attachment_keys()
  end

  # A field hidden by a field policy gets no sub-form. See
  # `Utils.form_fields/1`.
  defp set_form(socket, :update, _options) do
    %{record: record, resource: resource, ash_action: %{name: action}, scope: scope} =
      socket.assigns

    form =
      record
      |> AshPhoenix.Form.for_update(
        action,
        [context: stage_context(AshQuick.form_build_stage())] ++
          build_opts(resource, action, Utils.hidden_field_names(record), scope)
      )
      |> then(&add_nested_forms(&1, &1.form_keys))
      |> FormParams.prefill_form_has_many_args(socket)
      |> FormParams.prefill_changed_embedded_forms()
      |> opened()

    socket |> assign(form: form) |> AttachmentKeys.assign_issued_attachment_keys()
  end

  # The QuickView's `prefill_form/2`, read as params a browser would post. It
  # runs under the build stage, so the action's build-stage changes see it.
  defp prefill(form, socket) do
    case prefill_params(socket) do
      params when params == %{} -> form
      params -> AshPhoenix.Form.validate(form, posted(params, form.form_keys), errors: false)
    end
  end

  defp prefill_params(%{view: view} = socket) do
    if is_atom(view) and function_exported?(view, :__ash_quick_prefill_form__, 2) do
      case view.__ash_quick_prefill_form__(socket, socket.assigns.options) do
        %{} = params when not is_struct(params) ->
          params

        other ->
          raise ArgumentError,
                "prefill_form/2 must return a map of params, got: #{inspect(other)}"
      end
    else
      %{}
    end
  end

  # String keys, and a sub-form's rows as the indexed map a browser posts.
  defp posted(params, form_keys) do
    Map.new(params, fn {key, value} ->
      key = to_string(key)
      config = Enum.find_value(form_keys, fn {name, opts} -> to_string(name) == key && opts end)
      {key, posted_value(value, config)}
    end)
  end

  defp posted_value(rows, config) when is_list(rows) and is_list(config) do
    rows
    |> Enum.with_index()
    |> Map.new(fn {row, index} -> {to_string(index), posted_value(row, config)} end)
  end

  defp posted_value(%{} = row, config) when is_list(config) and not is_struct(row),
    do: posted(row, config[:forms] || [])

  defp posted_value(value, _config), do: value

  # A bulk form is built with these too, so it reads a post and words an error
  # as a single form does.
  @doc false
  def build_opts(resource, action, hidden, scope) do
    [
      forms:
        resource |> Utils.nested_forms(action, hidden) |> FormParams.with_nested_transforms(),
      transform_params: &FormParams.transform_nested_params/3,
      transform_errors: &ActionErrors.renderable_vars/2,
      scope: scope
    ]
  end

  # Building the form ran the action's changes once, under the build stage.
  # `AshPhoenix.Form.validate/3` builds a new changeset every time, so what the
  # build set would be lost. It is kept as the form's initial params, and from
  # here every validate runs under the validate stage.
  defp opened(form) do
    built = built_input_params(form)
    form = put_stage(form, AshQuick.form_validate_stage())

    if map_size(built) == 0 do
      form
    else
      AshPhoenix.Form.validate(form, Map.merge(form.raw_params || %{}, built), errors: false)
    end
  end

  # Each action input that the built changeset has a value for and the params do
  # not. An input at its static default, or an attribute at the record's own
  # value, is left out: in the params it would look posted. For example `[]` for
  # an attachment list would read as emptied by its ✕.
  defp built_input_params(form) do
    held = form.raw_params || %{}
    nested = form.form_keys |> Keyword.keys() |> MapSet.new(&to_string/1)

    form.resource
    |> Ash.Resource.Info.action_inputs(form.action)
    |> MapSet.new(&to_string/1)
    |> Enum.reject(&(MapSet.member?(nested, &1) or Map.has_key?(held, &1)))
    |> Enum.flat_map(fn key ->
      case built_value(form.source, key) do
        {:ok, value} -> [{key, value}]
        :error -> []
      end
    end)
    |> Map.new()
  end

  defp built_value(changeset, key) do
    argument = Enum.find(changeset.action.arguments, &(to_string(&1.name) == key))
    attribute = Ash.Resource.Info.attribute(changeset.resource, key)

    cond do
      argument ->
        changeset
        |> Ash.Changeset.fetch_argument(argument.name)
        |> unless_unbuilt([nil, static_default(argument)])

      attribute && Ash.Changeset.changing_attribute?(changeset, attribute.name) ->
        {:ok, Ash.Changeset.get_attribute(changeset, attribute.name)}
        |> unless_unbuilt([unbuilt_value(changeset, attribute)])

      true ->
        :error
    end
  end

  defp unless_unbuilt({:ok, value}, unbuilt),
    do: if(value in unbuilt, do: :error, else: {:ok, value})

  defp unless_unbuilt(:error, _unbuilt), do: :error

  defp unbuilt_value(%{action_type: :create}, attribute), do: static_default(attribute)
  defp unbuilt_value(changeset, attribute), do: Map.get(changeset.data, attribute.name)

  defp static_default(%{default: default})
       when not is_function(default) and not is_tuple(default),
       do: default

  defp static_default(_input), do: :no_static_default

  # A single sub-form with no value is added empty, so its inputs are drawn.
  defp add_nested_forms(form, form_keys) do
    form_keys
    |> Enum.reject(&(Map.has_key?(form.forms, elem(&1, 0)) or elem(&1, 1)[:type] == :list))
    |> Enum.reduce(form, fn {field_name, _}, form_acc ->
      form_acc |> AshPhoenix.Form.add_form(form.name <> "[#{field_name}]", validate?: false)
    end)
  end

  @events ~w(cancel-upload add-form remove-form remove-attachment validate save)

  @doc false
  def events, do: @events

  # When the page shows the forbidden panel, a form event sent by hand is
  # refused.
  defp handle_form_events(event, params, socket, options) when event in @events do
    case FormView.held_refusal(socket.assigns) do
      :ok ->
        handle_open_form_events(event, params, socket, options)

      {:forbidden, message} ->
        {:halt, put_flash(socket, :error, message || ActionErrors.forbidden_message())}
    end
  end

  # The page under the modal still sends events: LiveView's form recovery
  # replays its `phx-change` forms on reconnect. The QuickView has no clause for
  # them while the form's hook is attached, so they are dropped. Any other event
  # is the host's and is passed on.
  defp handle_form_events(event, _params, socket, _options) do
    if event in ListUtils.events() or event in DetailsUtils.events(),
      do: {:halt, socket},
      else: {:cont, socket}
  end

  defp handle_open_form_events("cancel-upload", params, socket, _options) do
    {:halt, socket |> cancel_upload(params["entry"], params["ref"]) |> clear_flash()}
  end

  defp handle_open_form_events("add-form", %{"path" => path}, socket, _options) do
    form = AshPhoenix.Form.add_form(socket.assigns.form, path)

    {:halt,
     socket
     |> assign(form: form)
     |> FormStateFlow.store(:validate)
     |> FormUploads.allow_image_upload(form)
     |> FormAttachments.clear_form_flash()}
  end

  defp handle_open_form_events("remove-form", %{"path" => path}, socket, _options) do
    held = socket.assigns.form
    form = AshPhoenix.Form.remove_form(held, path)

    {:halt,
     socket
     |> FormUploads.follow_removed_sub_form(held, form, path)
     |> assign(form: form)
     |> FormStateFlow.store(:validate)
     |> FormAttachments.clear_form_flash()}
  end

  # The ✕ beside a stored file. The page sends the field and, in a list, the
  # position.
  #
  # Without a position it empties a single optional attachment. With one it
  # removes that item of an array attribute. Anything else is ignored.
  defp handle_open_form_events("remove-attachment", %{"field" => name} = params, socket, _options)
       when is_binary(name) and not is_map_key(params, "index") do
    case FormAttachments.clearable_attachment_field(socket.assigns.form, name) do
      %{} = field ->
        cleared = Map.get(socket.assigns, :ash_quick_cleared_attachments, MapSet.new())

        {:halt,
         socket
         |> assign(ash_quick_cleared_attachments: MapSet.put(cleared, field.name))
         |> FormAttachments.put_field_value(field, nil)
         |> clear_flash()}

      nil ->
        {:halt, socket}
    end
  end

  defp handle_open_form_events("remove-attachment", params, socket, _options) do
    form = socket.assigns.form

    with %{"field" => name, "index" => index} when is_binary(name) <- params,
         %{} = field <- FormAttachments.held_attachments_field(form, name),
         {:ok, position} <- attachment_position(index),
         held when is_list(held) and position < length(held) <-
           FormAttachments.held_attachments(form, field) do
      {:halt,
       socket
       |> FormAttachments.put_field_value(field, List.delete_at(held, position))
       |> clear_flash()}
    else
      _nothing_to_remove -> {:halt, socket}
    end
  end

  # A form with only upload inputs, or a confirmation, posts no `form` params.
  # That is an empty form.
  defp handle_open_form_events(event, params, socket, options)
       when event in ["validate", "save"] and not is_map_key(params, "form") do
    handle_open_form_events(event, Map.put(params, "form", %{}), socket, options)
  end

  defp handle_open_form_events("validate", %{"form" => params} = event, socket, _options) do
    params =
      params
      |> FieldErrors.mark_used(event["_target"])
      |> FormParams.put_emptied_selections()
      |> FormAttachments.carry_uploaded_attachments(socket.assigns.form)
      |> FormParams.maybe_put_has_many(socket.assigns.form, held_names(socket))

    {held, params} = hold_back(socket, params)

    case AttachmentKeys.validate_issued(held, params, socket) do
      {_params, form} ->
        # A row the page did not add (from a reconnect's replay) gets its
        # uploads here.
        {:halt,
         socket
         |> assign(form: form)
         |> FormStateFlow.store(:validate)
         |> FormUploads.allow_image_upload(form)
         |> FormAttachments.clear_form_flash()}

      :refused ->
        {:halt, socket}
    end
  end

  defp handle_open_form_events("save", %{"form" => params}, socket, _options) do
    params =
      params
      |> FormParams.put_emptied_selections()
      |> FormAttachments.carry_uploaded_attachments(socket.assigns.form)

    {held, params} = hold_back(socket, params)
    socket = assign(socket, form: held)

    case AttachmentKeys.validate_issued(held, params, socket) do
      {params, form} -> submit_form(form, params, socket)
      :refused -> {:halt, put_flash(socket, :error, ActionErrors.forbidden_message())}
    end
  end

  defp handle_open_form_events(_, _, socket, _options), do: {:cont, socket}

  defp held_names(socket), do: FormStateFlow.held_names(socket.assigns[:ash_quick_form_state])

  # See `FormStateFlow.hold_back/3`.
  defp hold_back(socket, params) do
    FormStateFlow.hold_back(
      socket.assigns.form,
      params,
      socket.assigns[:ash_quick_form_state]
    )
  end

  defp submit_form(form, params, socket) do
    # The state is built first, because the save checks it before storing files.
    socket =
      assign(socket, ash_quick_form_state: FormStateFlow.build(form, :submit, socket))

    # A socket upload the store refuses is left out and the save continues. A
    # flash says so.
    {upload_params, {refused, stored_keys}} =
      params
      |> FormParams.maybe_put_has_many(form, held_names(socket))
      |> FormAttachments.upload_images(socket, form)

    # A socket upload's key is made as the save consumes the entry. If the save
    # fails the key stays in the form, so it must be recorded as issued.
    socket =
      stored_keys
      |> Enum.reduce(socket, fn {key, upload_name}, socket ->
        AttachmentKeys.mint_attachment_key(socket, key, upload_name)
      end)
      |> FormAttachments.flash_failed_uploads(refused)

    # The post is validated once, under the submit stage.
    checked =
      socket.assigns.form
      |> put_stage(AshQuick.form_submit_stage())
      |> SubForms.validate(upload_params, errors: false)

    checked
    |> submit(socket)
    |> run_submit(socket.assigns.ash_quick_form_state, params, socket)
  end

  defp run_submit(result, state, params, socket) do
    socket = socket |> PrintUtils.print(result) |> DownloadUtils.deliver(result)

    case result do
      {:ok, rec} ->
        socket = assign(socket, ash_quick_minted_attachment_keys: %{})
        handle_success(rec, params, socket.assigns.ash_action.name, socket)

      # All messages come from `AshQuick.LiveView.ActionErrors`, so every page
      # words an error the same way.
      {:error, %{source: %{errors: [%Ash.Error.Changes.StaleRecord{} = error]}}} ->
        log_failed_save(socket, fn -> "the record changed since it was loaded" end)

        {:halt, put_flash(socket, :error, ActionErrors.user_facing_message(error))}

      {:error, form} ->
        log_failed_save(socket, fn -> FormSaveErrors.describe_failed_save(form) end)

        case FormSaveErrors.input_errors(form) do
          # No input error anywhere: the failure gets the general message.
          [] ->
            {:halt, put_flash(socket, :error, FormSaveErrors.failed_save_message(form))}

          # The form stays open. An error on a field the state holds back has no
          # input, so it is flashed.
          _errors ->
            socket =
              FormSaveErrors.flash_unplaced_errors(
                socket,
                form,
                Map.get(socket.assigns, :scope),
                state
              )

            {:halt,
             socket
             |> assign(form: put_stage(form, AshQuick.form_validate_stage()))
             |> FormStateFlow.store(:validate)}
        end
    end
  end

  # Timed as `[:ash_quick, :form, :submit]`. `form` is already validated with
  # the post, so it is not validated again.
  defp submit(form, socket) do
    scope = Map.get(socket.assigns, :scope)

    AshQuick.Telemetry.span(
      [:form, :submit],
      %{
        quick_view: socket.view,
        resource: form.resource,
        action: form.action,
        type: form.type,
        scope: scope
      },
      fn ->
        result =
          AshPhoenix.Form.submit(form,
            params: nil,
            before_submit: &FormAttachments.reference_attachments(&1, scope),
            action_opts: action_opts(form)
          )

        {result, %{result: if(match?({:ok, _}, result), do: :ok, else: :error)}}
      end
    )
  end

  # A destroy only returns the record when asked. The print and the redirect
  # need it.
  defp action_opts(%AshPhoenix.Form{type: :destroy}),
    do: [context: run_context(), return_destroyed?: true]

  defp action_opts(_form), do: [context: run_context()]

  defp run_context do
    AshQuick.form_submit_stage()
    |> stage_context()
    |> Map.put(:action_source, AshQuick.form_source())
  end

  defp stage_context(stage), do: %{AshQuick.form_stage_key() => stage}

  # `AshPhoenix.Form.validate/3` and `submit/2` rebuild the changeset with the
  # form's build options, and the run's own `context` is merged only after the
  # changes ran. So the stage is put in the build options.
  defp put_stage(form, stage) do
    context = stage_context(stage)

    AshPhoenix.Form.update_options(
      form,
      &Keyword.update(&1, :context, context, fn held -> Map.merge(held, context) end)
    )
  end

  # `JS.push/2` sends the position as a number, a `phx-value-index` as a string.
  defp attachment_position(index) when is_integer(index) and index >= 0, do: {:ok, index}

  defp attachment_position(index) when is_binary(index) do
    case Integer.parse(index) do
      {position, ""} when position >= 0 -> {:ok, position}
      _not_a_position -> :error
    end
  end

  defp attachment_position(_index), do: :error

  # A failed save is logged at debug, and only what failed: field names, the
  # resource, the action and error modules. Never params, the form, the record,
  # the actor or an error struct, because they hold what was submitted.
  defp log_failed_save(socket, describe) do
    Logger.debug(fn ->
      "form save on #{inspect(socket.assigns.form.resource)}.#{socket.assigns.ash_action.name} " <>
        "refused: #{describe.()}"
    end)
  end

  # A destroy returns to the page it was opened from. If that page was the
  # destroyed record's own, it goes to the list. The check uses the record the
  # page showed, not the id in the URL, because an upper-cased UUID loads the
  # same record. Only on a details page, since a list patched to from one still
  # holds that record.
  defp handle_success(
         %{id: id},
         _form_params,
         _action,
         %{assigns: %{ash_action: %{type: :destroy}}} = socket
       ) do
    list_path =
      URLParams.full_path(
        socket.assigns.base_path,
        URLParams.to_list_params(socket.assigns.params)
      )

    url_id = socket.assigns.params.id

    path =
      case socket.assigns.ash_quick_background do
        %{params: %URLParams{id: shown}, record: %{id: ^id}} when shown != nil ->
          list_path

        %{params: %URLParams{id: ^url_id}, record: nil} ->
          list_path

        %{path: path} ->
          path

        nil ->
          list_path
      end

    {:halt,
     socket |> put_flash(:info, gettext("Record deleted successfully")) |> push_patch(to: path)}
  end

  # An update returns to the page it was opened from. A create goes to the new
  # record.
  defp handle_success(
         _record,
         _form_params,
         _action,
         %{assigns: %{ash_action: %{type: :update}, ash_quick_background: %{path: path}}} = socket
       ) do
    {:halt,
     socket |> put_flash(:info, gettext("Record saved successfully")) |> push_patch(to: path)}
  end

  defp handle_success(record, _form_params, _action, socket) do
    %{base_path: base_path, params: params} = socket.assigns

    details_params = params |> URLParams.to_details_params(record.id)
    details_path = URLParams.full_path(base_path, details_params)

    {:halt,
     socket
     |> put_flash(:info, gettext("Record saved successfully"))
     |> push_patch(to: details_path)}
  end
end
