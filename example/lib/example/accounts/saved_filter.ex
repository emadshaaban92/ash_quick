defmodule Example.Accounts.SavedFilter do
  @moduledoc """
  The list filters people saved, the store `:saved_filter_resource` names.

  AshQuick reads and writes it with the scope of the person at the list, so
  the policies below decide who sees and changes a saved filter. As
  generated, a person reads, renames and deletes only what they saved. See
  `AshQuick.SavedFilter.Store` for what AshQuick needs of this resource.
  """

  use Ash.Resource,
    domain: Example.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "saved_filters"
    repo Example.Repo

    references do
      # A saved filter is only its owner's, so it goes when its owner goes.
      reference :owner, on_delete: :delete
    end
  end

  resource do
    plural_name :saved_filters
  end

  actions do
    defaults [:destroy]

    read :read do
      primary? true

      # To keep one set of filters for each page, not for each resource,
      # compare the page a filter was saved on with the page that asks:
      #
      #     prepare fn query, _context ->
      #       case query.context[:quick_view] do
      #         nil -> query
      #         page -> Ash.Query.filter(query, context[:quick_view] == ^inspect(page))
      #       end
      #     end
      #
      # Ash warns about a preparation on a primary read. Add
      # `primary_read_warning?: false` to `use Ash.Resource` above.
    end

    create :create do
      primary? true
      accept [:name, :filter, :resource, :context]

      # The owner is the person saving, never an input: a caller cannot save
      # a filter in someone else's name.
      change relate_actor(:owner)
    end

    update :update do
      primary? true
      accept [:name]
    end
  end

  policies do
    policy action_type(:create) do
      authorize_if actor_present()
    end

    # Who may see a saved filter: only the person who saved it. To share
    # filters, add a check here, for example
    # `authorize_if actor_attribute_equals(:role, :admin)`.
    policy action_type(:read) do
      authorize_if expr(owner_id == ^actor(:id))
    end

    # Only the person who saved a filter renames or deletes it, even when it
    # is shared: other readers find it by its name.
    policy action_type([:update, :destroy]) do
      authorize_if expr(owner_id == ^actor(:id))
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
      constraints max_length: 60
    end

    # The filter as the list's link carries it. AshQuick reads it, and checks
    # it for the person who ticks it, each time it is applied.
    attribute :filter, :string do
      allow_nil? false
      public? true
      constraints trim?: false
    end

    # The module name of the resource the list reads.
    attribute :resource, :string, allow_nil?: false, public?: true

    # Where the filter was saved: `%{"quick_view" => "MyAppWeb.ProductLive"}`.
    attribute :context, :map, allow_nil?: false, default: %{}, public?: true

    timestamps()
  end

  relationships do
    belongs_to :owner, Example.Accounts.User do
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :unique_name, [:owner_id, :resource, :name]
  end
end
