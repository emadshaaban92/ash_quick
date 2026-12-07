defmodule AshQuick.LiveView.DetailsUtils do
  @moduledoc false
  require Ash.Query
  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 2]
  use Gettext, backend: AshQuick.Gettext

  alias Ash.Resource.Actions
  alias AshQuick.Labels
  alias AshQuick.LiveView.ActionErrors
  alias AshQuick.LiveView.QuickField
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.Liveness
  alias AshQuick.LiveView.Neighbours
  alias AshQuick.LiveView.Utils
  alias AshQuick.LiveView.QuickView.Options

  def do_handle_params(
        socket,
        %URLParams{} = params,
        %Actions.Read{} = _action,
        %Options{} = options
      ) do
    socket
    |> detach_hook(:quick_view_events_hook, :handle_event)
    |> attach_hook(:quick_view_events_hook, :handle_event, fn
      event, params, socket -> handle_details_events(event, params, socket, options)
    end)
    |> detach_hook(:quick_view_info_hook, :handle_info)
    |> attach_hook(:quick_view_info_hook, :handle_info, fn
      message, socket -> handle_details_info(message, socket, options)
    end)
    |> detach_hook(:quick_view_async_hooks, :handle_async)
    |> attach_hook(:quick_view_async_hooks, :handle_async, fn
      _name, _result, socket -> {:cont, socket}
    end)
    |> Neighbours.on_details(params)
    |> AshPhoenix.LiveView.keep_live(
      :record,
      &load_record!(&1, params, options),
      Liveness.details_options(
        options,
        params,
        AshQuick.Scope.tenant(socket.assigns.scope),
        socket.assigns.ash_action
      )
    )
    |> set_title(options)
  end

  def load_record!(socket, %URLParams{id: id, read_args: read_args}, %Options{} = options) do
    read = Ash.Resource.Info.action(options.resource, read_action_name(socket, options))

    # The URL's read arguments can be those of the list the page was opened
    # from, and Ash refuses an input the action does not declare.
    read_args = Map.take(read_args, Enum.map(read.arguments, & &1.name))

    options.resource
    |> Ash.Query.for_read(read.name, read_args, scope: socket.assigns.scope)
    |> Ash.Query.filter(id == ^id)
    |> Utils.load_fields(options.details_fields, strict?: true)
    |> Ash.Query.load(options.load ++ options.details_load, strict?: true)
    |> then(&Ash.Query.load(&1, actor_load(options.resource, &1.tenant), strict?: true))
    |> then(
      &Ash.Query.load(&1, related_hint_load(options.resource, options.details_fields, &1.tenant))
    )
    |> Utils.load_display_label()
    |> Ash.read_one()
    |> case do
      {:ok, record} -> record
      _ -> nil
    end
  end

  @doc false
  # What the details header needs loaded for the actors: the relationships, down
  # to the actor's label and hint.
  #
  # Built from what the resource declared, because loading a relationship it
  # does not have would fail the read.
  #
  # Loaded here and not in a global preparation: the actor resource has these
  # fields itself, so a preparation would recurse, and every other read would
  # pay for the joins.
  def actor_load(resource, tenant \\ nil) do
    case AshQuick.Config.actor_resource() do
      nil ->
        []

      actor ->
        fields =
          Utils.label_fields(actor, tenant) ++ Utils.hint_fields(actor, tenant)

        resource |> AshQuick.Info.actor_fields() |> Enum.map(&{&1, fields})
    end
  end

  @doc false
  # The display hint of each record a field names (see
  # `QuickField.names_record?/2`). The page links that record and shows the hint
  # as a tooltip.
  def related_hint_load(resource, fields, tenant \\ nil) do
    for {chain, destination} <- linked_records(resource, fields),
        hint <- Utils.hint_fields(destination, tenant),
        uniq: true,
        do: chain |> List.foldr([hint], &[{&1, &2}]) |> hd()
  end

  @doc false
  # Every record the `fields` name, as the relationship chain and its resource.
  def linked_records(resource, fields) do
    fields
    |> Enum.flat_map(&QuickField.named_records(resource, &1.path))
    |> Enum.uniq()
  end

  # A refetch can happen after a patch to a form, when `ash_action` is no longer
  # a read. Then the configured details read action is used.
  defp read_action_name(socket, options) do
    case socket.assigns.ash_action do
      %Actions.Read{name: name} -> name
      _ -> options.details_default_action
    end
  end

  defp set_title(socket, %{resource: resource}) do
    resource_name = Ash.Resource.Info.short_name(resource) |> Labels.name()

    title =
      case AshQuick.Info.display_value(socket.assigns.record) do
        nil -> resource_name
        label -> gettext("%{resource} - %{record}", resource: resource_name, record: label)
      end

    socket |> assign(page_title: title)
  end

  defp handle_details_info(%{topic: topic, payload: %AshQuick.PubSub.Notice{}}, socket, _) do
    {:halt, AshPhoenix.LiveView.handle_live(socket, topic, :record)}
  end

  defp handle_details_info({:refetch, :record, refetch_info}, socket, _) do
    {:halt, AshPhoenix.LiveView.handle_live(socket, :refetch, :record, refetch_info)}
  end

  defp handle_details_info(_, socket, _options), do: {:cont, socket}

  # See `ListUtils.events/0`.
  @events ~w(row_action_click neighbour)

  @doc false
  def events, do: @events

  defp handle_details_events(event, _params, socket, _options) when event not in @events,
    do: {:cont, socket}

  defp handle_details_events(
         "row_action_click",
         %{"id" => id, "action_name" => action_name},
         socket,
         options
       ) do
    case options.resource |> Utils.record_actions() |> Utils.offered_action(action_name) do
      nil -> {:halt, put_flash(socket, :error, ActionErrors.forbidden_message())}
      action -> {:halt, row_action(id, action, socket, options)}
    end
  end

  defp handle_details_events("neighbour", %{"direction" => direction}, socket, options)
       when direction in ~w(previous next) do
    {:halt, Neighbours.cross_page(socket, String.to_existing_atom(direction), options)}
  end

  defp handle_details_events("neighbour", _params, socket, _options), do: {:halt, socket}

  defp handle_details_events(_, _, socket, _options), do: {:cont, socket}

  # Every action opens at its own URL over this page.
  #
  # With `record: nil` the page shows the 404 panel. The event can still be sent
  # by hand, so it is refused then.
  defp row_action(id, action, %{assigns: %{record: %{id: id}}} = socket, _options) do
    params = socket.assigns.params |> URLParams.to_action_params(action.name, id: id)
    push_patch(socket, to: URLParams.full_path(socket.assigns.base_path, params))
  end

  defp row_action(_id, _action, socket, _options) do
    put_flash(socket, :error, ActionErrors.forbidden_message())
  end
end
