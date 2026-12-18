defmodule AshQuick.SavedFilter.Store do
  @moduledoc """
  What the store of saved filters must have.

  A reader can save the filter applied on a list under a name, and tick it
  on and off later in the list's Filter menu. The saved filters are kept in
  an Ash resource in your app, the store. Name it once in config:

      config :ash_quick, saved_filter_resource: MyApp.SavedFilters.SavedFilter

  `mix igniter.install ash_quick` generates one, and
  `mix ash_quick.gen.saved_filters` generates one for an app that is already
  installed. With no store configured, no list shows a saved filter or a
  control to save one.

  ## The row

  Every store has an `id` primary key. A list's link names a ticked saved
  filter by it. Every store also has these attributes:

    * `name` — the name the reader typed, at most 60 characters.
    * `filter` — the filter as text, the same text a list keeps in its link
      (see `AshQuick.FilterText`). Store it as it is.
    * `resource` — the module name of the resource the list reads, as text.
      A saved filter is offered on every list over that resource.
    * `context` — a map. AshQuick writes `%{"quick_view" => name}` in it,
      the module name of the QuickView the filter was saved on.
    * `owner_id` — who saved it. A list's menu shows the reader's own
      filters first: those whose `owner_id` is the actor's `id`.

  ## The actions

  AshQuick calls four actions, each with the reader's scope. It never sets
  `authorize?: false`, so the store's policies decide who sees and changes
  a saved filter:

    * `:read` — lists the saved filters of one resource.
    * `:create` — accepts `name`, `filter`, `resource` and `context`.
    * `:update` — accepts `name`. AshQuick calls it only to rename.
    * `:destroy`

  AshQuick does not send `owner_id`. The store sets it from the actor, as
  the generated `:create` does with `change relate_actor(:owner)`. So no
  caller can save a filter in another person's name.

  AshQuick finds a saved filter by its `id`, never by its name. Which names
  may not repeat is the store's rule: the generated store has an identity on
  `owner_id`, `resource` and `name`, so a person cannot save two filters
  with one name for one resource. A list tells the reader when the store
  refuses a name for that reason.

  ## Sharing filters

  The generated store starts with one rule: a person reads, renames and
  deletes only what they saved. It has one policy for `:read` and one for
  `:update` and `:destroy`.

  To share filters, widen the `:read` policy only. A reader then ticks a
  filter another person saved. Keep `:update` and `:destroy` to the owner
  unless you want others to rename and delete a shared filter.

  AshQuick never changes the `filter` text of a saved filter. To change
  what a filter finds, a reader saves a new one and deletes the old one.

  The application does not start when the configured store is missing an
  attribute or an action above. See `AshQuick.Config.validate!/0`.

  ## One list of filters per page

  By default every list over a resource offers the same saved filters. To
  split them by page, compare the two places that hold the page:

    * the row's `context` holds the QuickView it was saved on;
    * every call carries the current QuickView in the action's context, as
      `%{quick_view: MyAppWeb.ProductLive}`.

  A preparation on the store's `:read` can then keep only the filters saved
  on the page that asks:

      read :read do
        primary? true

        prepare fn query, _context ->
          case query.context[:quick_view] do
            nil -> query
            quick_view -> Ash.Query.filter(query, context[:quick_view] == ^inspect(quick_view))
          end
        end
      end

  Ash warns about a preparation on a primary read. Add
  `primary_read_warning?: false` to the store's `use Ash.Resource` to say
  it is meant.

  ## What a saved filter may do

  A list applies a saved filter whole, or not at all. It is refused, with a
  message, when one of its rows is on a field the reader may not filter by:
  a `sensitive?` field, a field that field policies hide from this reader,
  or a field that is gone. A list's own `filterable:` option does not limit
  a saved filter.
  """

  @name_max_length 60

  @attributes [:name, :filter, :resource, :context, :owner_id]

  @actions [
    read: [],
    create: [:name, :filter, :resource, :context],
    update: [:name],
    destroy: []
  ]

  @doc """
  The attributes every store has.

      iex> AshQuick.SavedFilter.Store.fields()
      [:name, :filter, :resource, :context, :owner_id]
  """
  def fields, do: @attributes

  @doc """
  The longest name a saved filter can have, in characters.

      iex> AshQuick.SavedFilter.Store.name_max_length()
      60
  """
  def name_max_length, do: @name_max_length

  @doc """
  What `store` is missing of the attributes and actions above, as a list of
  sentences. An empty list means the store can be used.
  """
  def violations(store) when is_atom(store) do
    if Ash.Resource.Info.resource?(store) do
      missing_key(store) ++ missing_attributes(store) ++ missing_actions(store)
    else
      ["#{inspect(store)} is not an Ash resource"]
    end
  end

  defp missing_key(store) do
    if Ash.Resource.Info.primary_key(store) == [:id],
      do: [],
      else: ["#{inspect(store)}'s primary key is not `id`"]
  end

  defp missing_attributes(store) do
    for name <- @attributes, is_nil(Ash.Resource.Info.attribute(store, name)) do
      "#{inspect(store)} has no `#{name}` attribute"
    end
  end

  defp missing_actions(store) do
    Enum.flat_map(@actions, fn {name, inputs} ->
      missing_action(store, name, inputs, Ash.Resource.Info.action(store, name))
    end)
  end

  defp missing_action(store, name, inputs, %{type: name} = action) do
    for input <- inputs, input not in Map.get(action, :accept, []) do
      "#{inspect(store)}'s `#{name}` action does not accept `#{input}`"
    end
  end

  defp missing_action(store, name, _inputs, _action) do
    ["#{inspect(store)} has no `#{name}` action of type `#{name}`"]
  end
end
