defmodule AshQuick.LiveView.ListBulk do
  @moduledoc false
  # The list's bulk actions: opening one for the ticked rows, its form, the run
  # and the flash about rows it did not write.
  import Phoenix.Component, only: [assign: 2, assign: 3]
  import Phoenix.LiveView, only: [put_flash: 3]
  use Gettext, backend: AshQuick.Gettext

  alias Ash.Resource.Actions
  alias AshQuick.Labels
  alias AshQuick.LiveView.ActionErrors
  alias AshQuick.LiveView.BulkActions
  alias AshQuick.LiveView.BulkForm
  alias AshQuick.LiveView.DownloadUtils
  alias AshQuick.LiveView.FieldErrors
  alias AshQuick.LiveView.FormParams
  alias AshQuick.LiveView.FormSaveErrors
  alias AshQuick.LiveView.FormStateFlow
  alias AshQuick.LiveView.ListRead
  alias AshQuick.LiveView.ListRows
  alias AshQuick.LiveView.ListUtils
  alias AshQuick.LiveView.Liveness
  alias AshQuick.LiveView.PrintUtils
  alias AshQuick.LiveView.Utils

  @error_classes [Ash.Error.Invalid, Ash.Error.Forbidden, Ash.Error.Framework, Ash.Error.Unknown]

  def handle_list_events("bulk_action", %{"action_name" => action_name}, socket, options) do
    case BulkActions.offered(socket.assigns[:bulk_actions], options.resource, action_name) do
      nil -> {:halt, refuse_bulk_action(socket)}
      action -> {:halt, open_bulk_action(action, socket, options)}
    end
  end

  # No bulk action is open, so the event was sent by hand.
  def handle_list_events(event, _params, %{assigns: %{ash_quick_bulk: nil}} = socket, _options)
      when event in ["bulk_validate", "bulk_save"] do
    {:halt, ListUtils.refuse_action(socket)}
  end

  # A confirmation, or a form whose inputs are all hidden, posts nothing.
  def handle_list_events(event, params, socket, options)
      when event in ["bulk_validate", "bulk_save"] and not is_map_key(params, "form") do
    handle_list_events(event, Map.put(params, "form", %{}), socket, options)
  end

  def handle_list_events("bulk_validate", %{"form" => params} = event, socket, _options) do
    {:halt, update_bulk_form(socket, params, event["_target"], :validate)}
  end

  def handle_list_events("bulk_save", %{"form" => params}, socket, options) do
    socket = update_bulk_form(socket, params, nil, :submit)

    case socket.assigns.ash_quick_bulk do
      %{form: %AshPhoenix.Form{} = form} = bulk ->
        if BulkForm.valid?(form) do
          input = BulkForm.input(form, options.resource, bulk.action)
          {:halt, run_bulk_action(bulk, input, socket, options)}
        else
          form = BulkForm.refused(form)

          # An error on a field the state holds back has no input, so it is
          # flashed.
          {:halt,
           socket
           |> FormSaveErrors.flash_unplaced_errors(form, socket.assigns.scope, bulk.state)
           |> put_bulk_form(bulk, form, :validate)}
        end

      bulk ->
        {:halt, run_bulk_action(bulk, %{}, socket, options)}
    end
  end

  def handle_list_events("bulk_close", _params, socket, _options) do
    {:halt, assign(socket, :ash_quick_bulk, nil)}
  end

  def handle_list_events(_, _, socket, _options), do: {:cont, socket}

  # Opened over the list, not at its own URL: a patch would reset the selection.
  # Authorization is left to the run, which checks each selected row. Asked here
  # without a row, a policy that needs one would refuse a selection it allows.
  #
  # A refused open closes any bulk action that was open.
  defp open_bulk_action(action, socket, options) do
    if ListUtils.selected_records(socket) == [] do
      refuse_bulk_action(socket)
    else
      scope = socket.assigns.scope

      form =
        if Utils.action_fields(options.resource, action.name, scope) != [],
          do: BulkForm.new(options.resource, action, scope)

      # Every input is hidden from the actor, so there is nothing they may set.
      if form && Utils.form_fields(form, scope) == [] do
        refuse_bulk_action(socket)
      else
        put_bulk_form(socket, %{action: action, form: nil, state: nil}, form, :build)
      end
    end
  end

  defp refuse_bulk_action(socket),
    do: socket |> assign(:ash_quick_bulk, nil) |> ListUtils.refuse_action()

  defp update_bulk_form(socket, params, target, stage) do
    case socket.assigns.ash_quick_bulk do
      %{form: %AshPhoenix.Form{} = form, action: action} = bulk ->
        params =
          params
          |> FieldErrors.mark_used(target)
          |> FormParams.put_emptied_selections()
          |> FormParams.maybe_put_has_many(form, FormStateFlow.held_names(bulk.state))

        put_bulk_form(socket, bulk, BulkForm.validate(form, params, action), stage)

      _confirmation ->
        socket
    end
  end

  # The form's state is built again from the form each time, after the
  # QuickView's `adjust_form/2`, as on a single form.
  defp put_bulk_form(socket, bulk, form, stage) do
    state = form && FormStateFlow.build(form, stage, socket, bulk?: true)
    assign(socket, :ash_quick_bulk, %{bulk | form: form, state: state})
  end

  defp run_bulk_action(%{action: action}, input, socket, options) do
    selected = ListUtils.selected_ids(socket)
    records = ListUtils.selected_records(socket)

    result =
      records |> timed_bulk_run(action, input, socket, options) |> in_selection_order(records)

    socket = socket |> PrintUtils.print(result) |> DownloadUtils.deliver(result)

    case result do
      # `transaction: :all` rolled back every row, so the modal stays open.
      %{status: :error, errors: errors} ->
        put_flash(socket, :error, bulk_error_message(errors, options.resource))

      # A bulk write that matches no row (a stale one) is not an error. The
      # returned records are the ones written. The rest are reported and stay
      # selected.
      %{records: written} ->
        written_ids = Enum.map(written || [], & &1.id)
        skipped_ids = selected -- written_ids
        data = ListRead.load_data!(socket, socket.assigns.params, options)
        shown = MapSet.new(data.results, & &1.id)

        socket
        |> assign(:ash_quick_bulk, nil)
        # The list is read again, so written rows that left the filter are gone.
        |> assign(data: data)
        |> assign(ListRows.fresh_screen(data))
        |> assign(
          selected_rows:
            Map.take(socket.assigns.selected_rows, Enum.filter(skipped_ids, &(&1 in shown)))
        )
        |> report_skipped_rows({options.resource, action}, length(selected), skipped_ids)
        |> Liveness.resync(:data, options)
        |> ListUtils.refresh_row_actions(options)
    end
  end

  # A bulk result has one error class per failed batch. They are unwrapped into
  # one class so `ActionErrors` can word the errors inside.
  defp bulk_error_message([_ | _] = errors, resource) do
    errors
    |> Enum.flat_map(fn
      %class{errors: [_ | _] = inner} when class in @error_classes -> inner
      error -> [error]
    end)
    |> Ash.Error.to_error_class()
    |> ActionErrors.user_facing_message(resource)
  end

  defp bulk_error_message(_no_errors, _resource), do: ActionErrors.generic_message()

  # Timed as `[:ash_quick, :bulk, :run]`.
  defp timed_bulk_run(records, action, input, socket, options) do
    AshQuick.Telemetry.span(
      [:bulk, :run],
      %{
        quick_view: socket.view,
        resource: options.resource,
        action: action.name,
        type: action.type,
        scope: socket.assigns.scope,
        selected: length(records)
      },
      fn ->
        result = bulk_run(records, action, input, socket)
        {result, %{written: written(result)}, %{status: result.status}}
      end
    )
  end

  # With `transaction: :all`, a run that did not succeed wrote nothing.
  defp written(%Ash.BulkResult{status: :success, records: records}), do: length(records || [])
  defp written(_rolled_back), do: 0

  # The context is stamped as on every run. A policy scoped to
  # `:ash_quick_list_bulk` decides what the menu shows, not what runs.
  defp bulk_run(records, %Actions.Update{} = action, input, socket) do
    Ash.bulk_update(records, action.name, input, bulk_opts(socket))
  end

  defp bulk_run(records, %Actions.Destroy{} = action, input, socket) do
    Ash.bulk_destroy(records, action.name, input, bulk_opts(socket))
  end

  defp bulk_opts(socket) do
    [
      scope: socket.assigns.scope,
      context: %{
        :action_source => AshQuick.form_source(),
        AshQuick.form_stage_key() => AshQuick.form_submit_stage()
      },
      # Always authorize: the run's policy, not the menu, is what refuses a
      # forged bulk event. A host scope with its own `Ash.Scope.ToOpts` may name
      # no actor, and a `:when_requested` domain would then skip authorization.
      authorize?: true,
      strategy: :stream,
      transaction: :all,
      stop_on_error?: true,
      return_records?: true,
      # The error is needed to word the flash.
      return_errors?: true,
      # One publication per written row. A failed run is rolled back and
      # publishes nothing.
      notify?: true
    ]
  end

  # A print follows the order of the rows on the list.
  defp in_selection_order(%Ash.BulkResult{records: [_ | _] = written} = result, records) do
    position =
      records |> Enum.with_index() |> Map.new(fn {record, index} -> {record.id, index} end)

    %{result | records: Enum.sort_by(written, &position[&1.id])}
  end

  defp in_selection_order(result, _records), do: result

  defp report_skipped_rows(socket, _action, _selected, []), do: socket

  defp report_skipped_rows(socket, action, selected, skipped_ids) do
    put_flash(socket, :error, skipped_rows_message(action, selected, length(skipped_ids)))
  end

  # Nothing was applied, so the flash says the action did not go through.
  defp skipped_rows_message({resource, action}, selected, selected) do
    ngettext(
      "%{action} was not applied. The selected row was not changed and is still selected: check it and try again.",
      "%{action} was not applied. The %{count} selected rows were not changed and are still selected: check them and try again.",
      selected,
      action: Labels.name(action.name, resource)
    )
  end

  defp skipped_rows_message({resource, action}, selected, skipped) do
    applied =
      ngettext(
        "%{action} applied to %{applied} of 1 selected row.",
        "%{action} applied to %{applied} of %{count} selected rows.",
        selected,
        action: Labels.name(action.name, resource),
        applied: selected - skipped
      )

    not_changed =
      ngettext(
        "The other row was not changed and is still selected: check it and try again.",
        "The other %{count} rows were not changed and are still selected: check them and try again.",
        skipped
      )

    applied <> " " <> not_changed
  end
end
