defmodule AshQuick.LiveView.SavedFilters do
  @moduledoc false
  # A list's saved filters: reading them from the store
  # (`AshQuick.SavedFilter.Store`), resolving the ones a URL ticks, and the
  # events that save, rename and delete one. Every call to the store carries
  # the reader's scope, so the store's policies decide what happens.
  require Ash.Query
  import Phoenix.LiveView, only: [put_flash: 3, push_patch: 2]
  import Phoenix.Component, only: [assign: 3]
  use Gettext, backend: AshQuick.Gettext

  alias AshQuick.LiveView.ActionErrors
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.FilterRecords
  alias AshQuick.LiveView.ListFilterGuard
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.QuickView.Options
  alias AshQuick.SavedFilter.Store

  # More than a menu can show. A reader past it finds the rest by deleting.
  @limit 100

  # A URL ticks at most this many, so a link cannot ask for a join of very
  # many filters.
  @max_ticked 10

  @events ~w(saved_filter_open_save saved_filter_save saved_filter_open_rename
             saved_filter_rename saved_filter_open_delete saved_filter_delete
             saved_filter_cancel)

  def events, do: @events

  defmodule Entry do
    @moduledoc false
    # One saved filter the reader may read. `id` is the record's key as a URL
    # holds it.
    defstruct [:id, :name, :record, rename?: false, delete?: false]
  end

  defmodule Ticked do
    @moduledoc false
    # A ticked saved filter, checked for this reader: its rows, the fields
    # they name as `filterable:` names them, and the records its record rows
    # hold, which its chip's title names.
    defstruct [:id, :name, :filter, :filterable, records: %{}]
  end

  def store, do: AshQuick.Config.saved_filter_resource()

  @doc """
  Resolves the entries of `params.selected_filters` that name no predefined
  filter against the reader's saved filters, and assigns:

    * `:saved_filters`: `%{entries: [Entry], create?: boolean}`, or `nil`
      with no store;
    * `:ticked_saved_filters`: the `Ticked` ones, which `apply/3` reads.

  An entry naming no saved filter the reader may read, and one whose filter
  this reader may not run whole, is dropped from the params with a flash.
  With no store, the params are returned as they are.
  """
  def resolve(socket, %URLParams{} = params, action, %Options{} = options) do
    case store() do
      nil ->
        {socket
         |> assign(:saved_filters, nil)
         |> assign(:ticked_saved_filters, [])
         |> assign(:saved_filter_dialog, nil), params}

      store ->
        socket = socket |> ensure_loaded(store, options) |> assign(:saved_filter_dialog, nil)
        resolve_ticked(socket, params, action, options, store)
    end
  end

  defp ensure_loaded(%{assigns: %{saved_filters: %{}}} = socket, _store, _options), do: socket
  defp ensure_loaded(socket, store, options), do: load(socket, store, options)

  defp resolve_ticked(socket, %URLParams{} = params, action, options, store) do
    predefined = MapSet.new(options.filters, & &1["name"])
    asked = Enum.reject(params.selected_filters, &MapSet.member?(predefined, &1))

    # A filter saved in another tab is not in the kept list yet.
    socket =
      if Enum.all?(asked, &entry(socket, &1)),
        do: socket,
        else: load(socket, store, options)

    {ticked, dropped} =
      asked
      |> Enum.uniq()
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {id, index}, {ticked, dropped} ->
        with true <- index < @max_ticked,
             %Entry{} = entry <- entry(socket, id),
             %Ticked{} = checked <- check(entry, options.resource, action, socket.assigns[:scope]) do
          {[checked | ticked], dropped}
        else
          false -> {ticked, [{id, :unavailable} | dropped]}
          nil -> {ticked, [{id, :unavailable} | dropped]}
          :refused -> {ticked, [{id, {:refused, entry(socket, id).name}} | dropped]}
        end
      end)

    # In the menu's order, whatever order the URL ticks them in.
    order =
      Map.new(Enum.with_index(socket.assigns.saved_filters.entries), fn {e, i} -> {e.id, i} end)

    socket = assign(socket, :ticked_saved_filters, Enum.sort_by(ticked, &order[&1.id]))

    case dropped do
      [] ->
        {socket, params}

      [{_id, reason} | _] ->
        gone = Enum.map(dropped, &elem(&1, 0))
        selected = Enum.reject(params.selected_filters, &(&1 in gone))

        {put_flash(socket, :error, dropped_message(reason)),
         %URLParams{params | selected_filters: selected}}
    end
  end

  # One message whether the filter is gone, another reader's or of another
  # resource, so a link cannot learn which ids exist.
  defp dropped_message(:unavailable),
    do: gettext("A filter in that link isn't available, so it was ignored.")

  defp dropped_message({:refused, name}),
    do:
      gettext("The saved filter “%{name}” can't be applied here, so it was ignored.",
        name: name
      )

  def failed_message,
    do: gettext("The saved filters couldn't be applied, so they were ignored.")

  defp entry(socket, id), do: Enum.find(socket.assigns.saved_filters.entries, &(&1.id == id))

  # A saved filter runs whole or not at all, so one row the guard would drop
  # refuses all of it. The guard is asked with the fields the filter itself
  # names, not the list's `filterable:`: a saved filter is not limited to
  # what this list's form offers, but it is still held to what a form could
  # write for this reader. Without that, a reader could tick a filter on a
  # `sensitive?` field, or one a field policy hides, and learn its values
  # from which rows come back.
  defp check(%Entry{record: record} = entry, resource, action, scope) do
    with text when is_binary(text) <- record.filter,
         {:ok, filter} <- CustomFilter.decode(text),
         true <- CustomFilter.applied?(filter),
         filterable = CustomFilter.named_specs(filter),
         {%CustomFilter{} = filter, false} <-
           ListFilterGuard.drop_refused(filter, resource, filterable, action, scope) do
      %Ticked{
        id: entry.id,
        name: entry.name,
        filter: filter,
        filterable: filterable,
        # Read here, so the chip's title runs no query as it renders.
        records:
          FilterRecords.held_by_field(
            resource,
            %URLParams{custom_filter: filter, filterable: filterable},
            scope
          )
      }
    else
      _refused -> :refused
    end
  end

  @doc "`query` narrowed by every ticked saved filter of `assigns`."
  def apply(query, assigns) do
    Enum.reduce(assigns[:ticked_saved_filters] || [], query, fn %Ticked{} = ticked, query ->
      ListFilterGuard.filter_query(query, ticked.filter, ticked.filterable, assigns[:scope])
    end)
  end

  @doc "Whether `assigns` holds a ticked saved filter."
  def ticked?(assigns), do: (assigns[:ticked_saved_filters] || []) != []

  @doc """
  Unticks every saved filter, after a read that failed with them: the socket
  and the params without them.
  """
  def untick_all(socket, %URLParams{} = params) do
    ids = Enum.map(socket.assigns.ticked_saved_filters, & &1.id)

    {socket |> assign(:ticked_saved_filters, []) |> put_flash(:error, failed_message()),
     %URLParams{params | selected_filters: Enum.reject(params.selected_filters, &(&1 in ids))}}
  end

  # The store

  defp load(socket, store, options) do
    scope = socket.assigns[:scope]

    entries =
      store
      |> Ash.Query.for_read(:read, %{}, scope: scope, context: context(socket))
      |> Ash.Query.filter(resource == ^resource_name(options.resource))
      |> Ash.Query.sort(name: :asc)
      |> Ash.Query.limit(@limit)
      |> Ash.read()
      |> case do
        {:ok, %{results: records}} -> records
        {:ok, records} -> records
        # A reader the store's policies refuse has no saved filters.
        {:error, _error} -> []
      end
      |> Enum.map(&to_entry(&1, socket))

    assign(socket, :saved_filters, %{
      entries: entries,
      create?: AshQuick.can?({store, :create}, scope, :ash_quick_list, can_opts(socket))
    })
  end

  defp to_entry(record, socket) do
    scope = socket.assigns[:scope]

    %Entry{
      id: to_string(record.id),
      name: record.name,
      record: record,
      rename?: AshQuick.can?({record, :update}, scope, :ash_quick_list, can_opts(socket)),
      delete?: AshQuick.can?({record, :destroy}, scope, :ash_quick_list, can_opts(socket))
    }
  end

  defp can_opts(socket), do: [context: %{quick_view: socket.view}]

  # The page a call comes from, for a store that keeps one set of filters per
  # page.
  defp context(socket),
    do: %{quick_view: socket.view, action_source: AshQuick.form_source()}

  defp resource_name(resource), do: inspect(resource)

  defp reload(socket, options), do: load(socket, store(), options)

  # Events

  def handle_list_events(_event, _params, %{assigns: %{saved_filters: nil}} = socket, _options),
    do: {:halt, socket}

  def handle_list_events("saved_filter_cancel", _params, socket, _options),
    do: {:halt, assign(socket, :saved_filter_dialog, nil)}

  def handle_list_events("saved_filter_open_save", params, socket, _options) do
    if saveable?(socket.assigns),
      do: {:halt, save_dialog(socket, normalize(params["name"]), nil)},
      else: {:halt, refuse(socket)}
  end

  def handle_list_events("saved_filter_save", params, socket, options) do
    if saveable?(socket.assigns),
      do: {:halt, save(socket, params, options)},
      else: {:halt, refuse(socket)}
  end

  def handle_list_events("saved_filter_open_rename", %{"saved_filter" => id}, socket, _options) do
    case entry(socket, id) do
      %Entry{rename?: true} = entry ->
        {:halt,
         assign(socket, :saved_filter_dialog, {:rename, entry, %{name: entry.name, error: nil}})}

      _other ->
        {:halt, refuse(socket)}
    end
  end

  def handle_list_events("saved_filter_rename", %{"saved_filter" => id} = params, socket, options) do
    case entry(socket, id) do
      %Entry{rename?: true} = entry -> {:halt, rename(socket, entry, params, options)}
      _other -> {:halt, refuse(socket)}
    end
  end

  def handle_list_events("saved_filter_open_delete", %{"saved_filter" => id}, socket, _options) do
    case entry(socket, id) do
      %Entry{delete?: true} = entry ->
        {:halt, assign(socket, :saved_filter_dialog, {:delete, entry})}

      _other ->
        {:halt, refuse(socket)}
    end
  end

  def handle_list_events("saved_filter_delete", %{"saved_filter" => id}, socket, options) do
    case entry(socket, id) do
      %Entry{delete?: true} = entry -> {:halt, delete(socket, entry, options)}
      _other -> {:halt, refuse(socket)}
    end
  end

  def handle_list_events(_event, _params, socket, _options), do: {:halt, refuse(socket)}

  # The event can be sent by hand, for a filter the reader may not read or
  # may not change. Both get one answer.
  defp refuse(socket) do
    socket
    |> assign(:saved_filter_dialog, nil)
    |> put_flash(:error, gettext("That saved filter isn't available."))
  end

  @doc """
  Whether the list offers "Save this filter": a store, a custom filter
  applied, and a reader the store lets create.
  """
  def saveable?(assigns) do
    match?(%{create?: true}, assigns[:saved_filters]) and
      match?(%URLParams{custom_filter: %CustomFilter{}}, assigns[:params])
  end

  defp save(socket, params, options) do
    name = normalize(params["name"])
    existing = Enum.find(socket.assigns.saved_filters.entries, &(&1.name == name))
    text = CustomFilter.to_string!(socket.assigns.params.custom_filter)

    cond do
      error = name_error(name) ->
        save_dialog(socket, name, error)

      is_nil(existing) ->
        create(socket, name, text, options)

      not existing.rename? ->
        save_dialog(socket, name, taken_message())

      params["replace"] == existing.id ->
        replace(socket, existing, text, options)

      true ->
        assign(socket, :saved_filter_dialog, {:replace, existing})
    end
  end

  defp save_dialog(socket, name, error),
    do: assign(socket, :saved_filter_dialog, {:save, %{name: name, error: error}})

  defp create(socket, name, text, options) do
    store()
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: name,
        filter: text,
        resource: resource_name(options.resource),
        context: %{"quick_view" => inspect(socket.view)}
      },
      scope: socket.assigns[:scope],
      context: context(socket)
    )
    |> Ash.create()
    |> case do
      {:ok, _record} ->
        saved(socket, options, gettext("Filter saved as “%{name}”.", name: name))

      {:error, error} ->
        save_dialog(socket, name, error_message(error))
    end
  end

  defp replace(socket, %Entry{} = existing, text, options) do
    case update(socket, existing, %{filter: text}) do
      {:ok, _record} ->
        saved(
          socket,
          options,
          gettext("Saved filter “%{name}” was replaced.", name: existing.name)
        )

      {:error, error} ->
        save_dialog(socket, existing.name, error_message(error))
    end
  end

  # The filter modal closes, and the list reads again: a replaced filter may
  # be ticked.
  defp saved(socket, options, message) do
    %URLParams{} = params = socket.assigns.params

    socket
    |> reload(options)
    |> assign(:saved_filter_dialog, nil)
    |> put_flash(:info, message)
    |> push_patch(
      to: URLParams.full_path(socket.assigns.path, %URLParams{params | show_custom_filter: false})
    )
  end

  defp rename(socket, %Entry{} = entry, params, options) do
    name = normalize(params["name"])

    taken? =
      Enum.any?(socket.assigns.saved_filters.entries, &(&1.name == name and &1.id != entry.id))

    cond do
      error = name_error(name) ->
        rename_dialog(socket, entry, name, error)

      taken? ->
        rename_dialog(socket, entry, name, taken_message())

      true ->
        case update(socket, entry, %{name: name}) do
          {:ok, _record} ->
            changed(socket, options, gettext("Saved filter renamed to “%{name}”.", name: name))

          {:error, error} ->
            rename_dialog(socket, entry, name, error_message(error))
        end
    end
  end

  defp rename_dialog(socket, entry, name, error),
    do: assign(socket, :saved_filter_dialog, {:rename, entry, %{name: name, error: error}})

  defp delete(socket, %Entry{} = entry, options) do
    entry.record
    |> Ash.Changeset.for_destroy(:destroy, %{},
      scope: socket.assigns[:scope],
      context: context(socket)
    )
    |> Ash.destroy()
    |> case do
      :ok ->
        changed(
          socket,
          options,
          gettext("Saved filter “%{name}” was deleted.", name: entry.name)
        )

      {:error, error} ->
        socket |> assign(:saved_filter_dialog, nil) |> put_flash(:error, error_message(error))
    end
  end

  # The list reads again from its URL: a deleted filter may be ticked, and a
  # renamed one names a chip.
  defp changed(socket, options, message) do
    %URLParams{} = params = socket.assigns.params
    socket = reload(socket, options)
    kept = MapSet.new(socket.assigns.saved_filters.entries, & &1.id)
    predefined = MapSet.new(options.filters, & &1["name"])

    selected =
      Enum.filter(params.selected_filters, &(&1 in predefined or MapSet.member?(kept, &1)))

    socket
    |> assign(:saved_filter_dialog, nil)
    |> put_flash(:info, message)
    |> push_patch(
      to:
        URLParams.full_path(socket.assigns.path, %URLParams{params | selected_filters: selected})
    )
  end

  defp update(socket, %Entry{record: record}, changes) do
    record
    |> Ash.Changeset.for_update(:update, changes,
      scope: socket.assigns[:scope],
      context: context(socket)
    )
    |> Ash.update()
  end

  defp error_message(error) do
    if ActionErrors.forbidden?(error),
      do: ActionErrors.forbidden_message(error),
      else: ActionErrors.user_facing_message(error, store())
  end

  defp normalize(name) when is_binary(name),
    do: name |> String.split() |> Enum.join(" ")

  defp normalize(_name), do: ""

  defp name_error(""), do: gettext("Enter a name.")

  defp name_error(name) do
    max = Store.name_max_length()

    if String.length(name) > max,
      do: ngettext("Use %{count} character or fewer.", "Use %{count} characters or fewer.", max)
  end

  defp taken_message, do: gettext("A saved filter with that name already exists.")
end
