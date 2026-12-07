defmodule Example.Test.NeighbourRows.Domain do
  @moduledoc "Holds the resource whose details pages step through an uncounted list."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule Example.Test.NeighbourRows do
  @moduledoc """
  A resource whose list action declares `countable false` and reads two rows
  a page, and a page over it.

  A details page's arrows then have no total to show, and find the end of
  the list by the page's `more?` alone.

  In ETS rather than Postgres, like `Example.Test.UncountedPages`. The table
  is shared, so only `ExampleWeb.NeighboursScenarioTest` writes to it.
  """
  use Ash.Resource,
    domain: Example.Test.NeighbourRows.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  actions do
    defaults [:read, create: [:code]]

    read :index do
      argument :search, :string

      prepare build(sort: [code: :asc])

      pagination do
        offset? true
        default_limit 2
        max_page_size 10
        countable false
      end
    end
  end

  ash_quick do
    display do
      label :code
    end

    versioning do
      enabled? false
    end

    audit do
      enabled? false
    end

    bookkeeping do
      inserted_at false
      inserted_by false
      updated_at false
      updated_by false
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :code, :string, allow_nil?: false, public?: true
  end
end

defmodule Example.Test.NeighbourRowsLive.Quick do
  @moduledoc """
  The page over `Example.Test.NeighbourRows`, routed only in the test build.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.NeighbourRows,
    list: [fields: [:code]],
    details: [fields: [:code]]
end
