defmodule Example.Test.SavedFiltersLive.Quick do
  @moduledoc """
  A list over `Example.Test.FilterFields` with a predefined filter, for the
  saved filters a reader ticks beside it. Routed only in the test build.
  """
  require Ash.Expr

  use AshQuick.LiveView.QuickView,
    resource: Example.Test.FilterFields,
    filters: [
      %{
        "name" => "active",
        "label" => "Active only",
        "expression" => Ash.Expr.expr(active == true)
      }
    ],
    list: [fields: [:code, :stage, :active], filterable: [:code, :stage, :salary, :note]],
    details: [fields: [:code]]
end

defmodule Example.Test.SavedFiltersNarrowLive.Quick do
  @moduledoc """
  A second list over `Example.Test.FilterFields`, with no predefined filter,
  whose form offers only the code. Routed only in the test build.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.FilterFields,
    list: [fields: [:code, :active], filterable: [:code]],
    details: [fields: [:code]]
end

defmodule Example.Test.PagedSavedFilter do
  @moduledoc """
  A store of saved filters that keeps one set for each page, as
  `AshQuick.SavedFilter.Store` describes it: its read keeps the filters
  saved on the QuickView that asks. In ETS, and named as the store only by
  the test that needs it.
  """
  require Ash.Query

  use Ash.Resource,
    domain: Example.Test.FilterFields.Domain,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    primary_read_warning?: false

  actions do
    defaults [:destroy]

    read :read do
      primary? true

      prepare fn query, _context ->
        case query.context[:quick_view] do
          nil -> query
          page -> Ash.Query.filter(query, context[:quick_view] == ^inspect(page))
        end
      end
    end

    create :create do
      primary? true
      accept [:name, :filter, :resource, :context]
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

    policy action_type([:read, :update, :destroy]) do
      authorize_if expr(owner_id == ^actor(:id))
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :filter, :string, allow_nil?: false, public?: true, constraints: [trim?: false]
    attribute :resource, :string, allow_nil?: false, public?: true
    attribute :context, :map, allow_nil?: false, default: %{}, public?: true
  end

  relationships do
    belongs_to :owner, Example.Accounts.User, allow_nil?: false, public?: true
  end
end

defmodule Example.Test.SharedSavedFilter do
  @moduledoc """
  A store of saved filters that every signed-in reader reads, that only the
  owner renames, and that nobody deletes. So a list is seen with a filter
  its reader may tick and not change. In ETS, and named as the store only
  by the test that needs it.
  """
  use Ash.Resource,
    domain: Example.Test.FilterFields.Domain,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:name, :filter, :resource, :context]
      change relate_actor(:owner)
    end

    update :update do
      primary? true
      accept [:name]
    end
  end

  policies do
    policy action_type([:create, :read]) do
      authorize_if actor_present()
    end

    policy action_type(:update) do
      authorize_if expr(owner_id == ^actor(:id))
    end

    policy action_type(:destroy) do
      forbid_if always()
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :filter, :string, allow_nil?: false, public?: true, constraints: [trim?: false]
    attribute :resource, :string, allow_nil?: false, public?: true
    attribute :context, :map, allow_nil?: false, default: %{}, public?: true
  end

  relationships do
    belongs_to :owner, Example.Accounts.User, allow_nil?: false, public?: true
  end
end

defmodule Example.Test.ClosedSavedFilter do
  @moduledoc """
  A store of saved filters that cannot be read: its policies refuse every
  reader but an admin, and its read fails for an admin too while
  `config :example, saved_filter_store_down: true` is set. In ETS, and named
  as the store only by the test that needs it.
  """
  use Ash.Resource,
    domain: Example.Test.FilterFields.Domain,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    primary_read_warning?: false

  actions do
    defaults [:destroy]

    read :read do
      primary? true

      prepare fn query, _context ->
        if Application.get_env(:example, :saved_filter_store_down),
          do: Ash.Query.add_error(query, "the store is down"),
          else: query
      end
    end

    create :create do
      primary? true
      accept [:name, :filter, :resource, :context]
      change relate_actor(:owner)
    end

    update :update do
      primary? true
      accept [:name]
    end
  end

  policies do
    policy always() do
      # A read's policy filters by default, and would answer no rows. Strict,
      # it answers `Ash.Error.Forbidden`.
      access_type :strict
      authorize_if actor_attribute_equals(:role, :admin)
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :name, :string, allow_nil?: false, public?: true
    attribute :filter, :string, allow_nil?: false, public?: true, constraints: [trim?: false]
    attribute :resource, :string, allow_nil?: false, public?: true
    attribute :context, :map, allow_nil?: false, default: %{}, public?: true
  end

  relationships do
    belongs_to :owner, Example.Accounts.User, allow_nil?: false, public?: true
  end
end
