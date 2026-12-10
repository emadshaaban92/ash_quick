defmodule AshQuick.LiveView.ListUtils do
  @moduledoc false
  # The list page: its params, events and messages, row selection and the row
  # actions menu. See also `ListRead`, `ListRows`, `ListFilterGuard`,
  # `ListExport`, `ListBulk` and `CellFilterMenu`.
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 2, assign: 3, assign_new: 3]

  alias Ash.Resource.Actions
  alias AshQuick.Labels
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.CellFilterMenu
  alias AshQuick.LiveView.Components.FilterForm
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.FilterRecords
  alias AshQuick.LiveView.ListBulk
  alias AshQuick.LiveView.ListExport
  alias AshQuick.LiveView.ListFilterGuard
  alias AshQuick.LiveView.ListRead
  alias AshQuick.LiveView.ListRows
  alias AshQuick.LiveView.Liveness
  alias AshQuick.LiveView.Neighbours
  alias AshQuick.LiveView.SavedFilters
  alias AshQuick.LiveView.Utils
  alias AshQuick.LiveView.QuickView.Options

  def do_handle_params(
        socket,
        %URLParams{} = params,
        %Actions.Read{get?: false} = action,
        %Options{} = options
      ) do
    {socket, params} = ListFilterGuard.drop_refused_rows(socket, params, action, options)
    {socket, params} = SavedFilters.resolve(socket, params, action, options)

    params =
      URLParams.allow_filter_form(params, ListFilterGuard.offered_fields(socket, action, options))

    {socket, params, page} =
      socket |> forget_held_filter(params) |> ListRead.initial_read(params, options)

    socket
    |> assign(:params, params)
    |> Neighbours.listed(params, action)
    # The records the filter's chips name.
    |> assign(
      :filter_records,
      FilterRecords.held_by_field(options.resource, params, socket.assigns[:scope])
    )
    |> assign(ListRows.fresh_screen(page))
    |> assign(:selected_rows, %{})
    |> assign(:export_data, ListExport.running_export(socket))
    # Kept across patches, so a failed export can still be retried.
    |> assign_new(:export_format, fn -> nil end)
    |> assign(:row_actions, nil)
    |> assign(:cell_menu, nil)
    |> detach_hook(:quick_view_events_hook, :handle_event)
    |> attach_hook(:quick_view_events_hook, :handle_event, fn
      event, params, socket -> handle_list_events(event, params, socket |> clear_flash(), options)
    end)
    |> detach_hook(:quick_view_info_hook, :handle_info)
    |> attach_hook(:quick_view_info_hook, :handle_info, fn
      message, socket -> handle_list_info(message, socket, options)
    end)
    |> detach_hook(:quick_view_async_hooks, :handle_async)
    |> attach_hook(:quick_view_async_hooks, :handle_async, fn
      _name, _result, socket -> {:cont, socket}
    end)
    |> set_title(options)
    |> AshPhoenix.LiveView.keep_live(
      :data,
      &ListRows.refetch_rows(&1, params, options),
      [
        initial: page,
        results: :lose,
        after_fetch: &ListRows.after_refetch(&1, &2, params, options)
      ] ++
        Liveness.list_options(
          options,
          AshQuick.Scope.tenant(socket.assigns.scope),
          socket.assigns.ash_action
        )
    )
  end

  # A filter that timed out is kept for the form while the form stays open with
  # no other filter. See `ListRead.initial_read/3`.
  defp forget_held_filter(socket, %URLParams{show_custom_filter: true, custom_filter: nil}),
    do: assign_new(socket, :held_filter, fn -> nil end)

  defp forget_held_filter(socket, _params), do: assign(socket, :held_filter, nil)

  defp set_title(socket, %{resource: resource}) do
    title =
      case Ash.Resource.Info.plural_name(resource) do
        nil -> "#{Ash.Resource.Info.short_name(resource)}s" |> Labels.name()
        name -> name |> Labels.name()
      end

    socket |> assign(page_title: title)
  end

  # Every event the list handles. Any other name is the host's and goes to the
  # QuickView module. `FormUtils` uses the list to drop these events under the
  # action modal.
  @events ~w(search page_size new_click export close-export-modal bulk_action bulk_validate
             bulk_save bulk_close row_actions_open row_action_click toggle-filter
             table-form-change reload_list cell_filter_open cell_filter remove_filter_chip
             open_custom_filter) ++ SavedFilters.events()

  @doc false
  def events, do: @events

  # Handled in `ListExport`, `ListBulk` and `CellFilterMenu`.
  @export_events ~w(export close-export-modal)
  @bulk_events ~w(bulk_action bulk_validate bulk_save bulk_close)
  @cell_filter_events ~w(cell_filter_open cell_filter)
  @saved_filter_events SavedFilters.events()

  defp handle_list_events(event, _params, socket, _options) when event not in @events,
    do: {:cont, socket}

  defp handle_list_events(event, params, socket, options) when event in @export_events,
    do: ListExport.handle_list_events(event, params, socket, options)

  defp handle_list_events(event, params, socket, options) when event in @bulk_events,
    do: ListBulk.handle_list_events(event, params, socket, options)

  defp handle_list_events(event, params, socket, options) when event in @cell_filter_events,
    do: CellFilterMenu.handle_list_events(event, params, socket, options)

  defp handle_list_events(event, params, socket, options) when event in @saved_filter_events,
    do: SavedFilters.handle_list_events(event, params, socket, options)

  defp handle_list_events("search", %{"search" => search}, socket, _options) do
    params =
      socket.assigns.params
      |> URLParams.change_search(search)

    {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}
  end

  defp handle_list_events("page_size", %{"limit" => limit}, socket, _options) do
    params = URLParams.change_limit(socket.assigns.params, limit)

    {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}
  end

  # The bar's Reload: reads the list fresh from its URL.
  defp handle_list_events("reload_list", _, socket, _) do
    {:halt,
     push_patch(socket, to: URLParams.full_path(socket.assigns.path, socket.assigns.params))}
  end

  # A chip's ✕ removes its node from the filter. An unknown node removes
  # nothing.
  defp handle_list_events("remove_filter_chip", %{"node" => uuid}, socket, _)
       when is_binary(uuid) do
    params = socket.assigns.params

    case params.custom_filter do
      %CustomFilter{} = filter ->
        params = URLParams.change_custom_filter(params, CustomFilter.without(filter, uuid))
        {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}

      nil ->
        {:halt, socket}
    end
  end

  defp handle_list_events("remove_filter_chip", _, socket, _), do: {:halt, socket}

  # A group's chip opens the filter form, which shows the group's rows.
  defp handle_list_events("open_custom_filter", _, socket, _) do
    %URLParams{} = params = socket.assigns.params
    params = %URLParams{params | show_custom_filter: true}
    {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}
  end

  defp handle_list_events("new_click", _, socket, _) do
    params =
      socket.assigns.params
      |> URLParams.to_action_params(:create)

    {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}
  end

  # Resolved on open, not on render. See `ListView.record_actions/1`.
  defp handle_list_events("row_actions_open", %{"id" => id}, socket, options) do
    {:halt, assign_row_actions(socket, id, options)}
  end

  defp handle_list_events(
         "row_action_click",
         %{"id" => id, "action_name" => action_name},
         socket,
         options
       ) do
    case options.resource |> Utils.record_actions() |> Utils.offered_action(action_name) do
      nil -> {:halt, refuse_action(socket)}
      action -> {:halt, row_action(id, action, socket, options)}
    end
  end

  defp handle_list_events("toggle-filter", %{"name" => filter_name}, socket, _) do
    params =
      socket.assigns.params
      |> URLParams.toggle_filter(filter_name)

    {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}
  end

  defp handle_list_events("table-form-change", %{"_target" => ["all"], "all" => "on"}, socket, _) do
    {:halt,
     socket
     |> assign(
       :selected_rows,
       socket.assigns.data.results |> Enum.into(%{"all" => "on"}, &{&1.id, "on"})
     )}
  end

  defp handle_list_events(
         "table-form-change",
         %{"_target" => ["all"]},
         %{assigns: %{selected_rows: %{"all" => "on"}}} = socket,
         _
       ) do
    {:halt, socket |> assign(:selected_rows, %{})}
  end

  defp handle_list_events("table-form-change", %{} = changes, socket, _) do
    {:halt, socket |> assign(:selected_rows, changes |> Map.drop(["_target", "all"]))}
  end

  defp handle_list_events(_, _, socket, _options), do: {:cont, socket}

  def selected_ids(socket) do
    for {id, "on"} <- socket.assigns.selected_rows, id != "all", do: id
  end

  # Only rows the list is showing.
  def selected_records(socket) do
    selected = selected_ids(socket)
    Enum.filter(socket.assigns.data.results, &(&1.id in selected))
  end

  # Every action opens at its own URL over this list.
  #
  # An id that is not on the list is refused, because the event can be sent by
  # hand.
  defp row_action(id, action, socket, _options) do
    if Enum.any?(socket.assigns.data.results, &(&1.id == id)) do
      params = socket.assigns.params |> URLParams.to_action_params(action.name, id: id)
      push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))
    else
      refuse_action(socket)
    end
  end

  defp handle_list_info(
         %{topic: topic, payload: %AshQuick.PubSub.Notice{} = notice},
         socket,
         options
       ) do
    # Only for a topic this list still listens on. A late message for a dropped
    # topic would leave a refetch that never runs.
    subscribed? =
      case get_in(socket.assigns, [:ash_live_config, :data, :subscribed_topics]) do
        nil -> true
        topics -> topic in topics
      end

    case subscribed? and ListRows.note_notice(socket, topic, notice, options) do
      {:ok, socket} -> {:halt, AshPhoenix.LiveView.handle_live(socket, topic, :data)}
      _ignored -> {:halt, socket}
    end
  end

  # A delayed refetch can arrive after a patch to an action form. The list's
  # callback needs a read action, so the refetch is dropped. Closing the modal
  # reads the list again.
  defp handle_list_info({:refetch, :data, _refetch_info}, socket, _)
       when not is_struct(socket.assigns.ash_action, Actions.Read),
       do: {:halt, socket}

  defp handle_list_info({:refetch, :data, refetch_info}, socket, _) do
    {:halt, AshPhoenix.LiveView.handle_live(socket, :refetch, :data, refetch_info)}
  end

  # Apply with no values: no filter, and the form closes.
  defp handle_list_info({FilterForm, :none}, socket, _) do
    %URLParams{} = params = URLParams.change_custom_filter(socket.assigns.params, nil)
    params = %URLParams{params | show_custom_filter: false}

    {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}
  end

  defp handle_list_info({FilterForm, custom_filter}, socket, _) do
    params =
      socket.assigns.params
      |> URLParams.change_custom_filter(custom_filter)

    {:halt, push_patch(socket, to: URLParams.full_path(socket.assigns.path, params))}
  end

  defp handle_list_info(_, socket, _options), do: {:cont, socket}

  def refuse_action(socket) do
    socket |> put_flash(:error, AshQuick.LiveView.ActionErrors.forbidden_message())
  end

  # The id comes from the button's `phx-value-id`, so it is a string whatever
  # the key's type, and the open row is kept under the record's own id. An id
  # of no row on the page opens nothing.
  defp assign_row_actions(socket, id, %Options{resource: resource}) do
    row_actions =
      case Enum.find(socket.assigns.data.results, &(to_string(&1.id) == to_string(id))) do
        nil ->
          nil

        record ->
          %{id: record.id, actions: record_actions(record, resource, socket.assigns.scope)}
      end

    assign(socket, :row_actions, row_actions)
  end

  # An action changes what the open menu should offer next (Deactivate becomes
  # Activate), so the open row's actions are resolved again.
  def refresh_row_actions(socket, options) do
    case socket.assigns.row_actions do
      %{id: id} -> assign_row_actions(socket, id, options)
      nil -> socket
    end
  end

  defp record_actions(record, resource, scope) do
    resource
    |> Utils.record_actions()
    |> Utils.reject_redundant_activation(record)
    |> Enum.filter(&AshQuick.can?({record, &1}, scope, :ash_quick_list))
  end
end
