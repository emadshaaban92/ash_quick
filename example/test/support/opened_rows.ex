defmodule Example.Test.OpenedRows.Domain do
  @moduledoc "Holds the resource with no action named `:read`."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule Example.Test.OpenedRows do
  @moduledoc """
  A resource with no action named `:read`, and a page over it.

  The first page's details read is `:open`. It requires the `shelved`
  argument and returns only the rows that match it. A form over a row has to
  read the row through it, with the URL's arguments. The second page names no details read, so it falls to the
  primary read `:every`.

  In ETS rather than Postgres, like `Example.Test.DefaultPages`. The table is
  shared, so only `ExampleWeb.OpenedRowsScenarioTest` writes to it.
  """
  use Ash.Resource,
    domain: Example.Test.OpenedRows.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  actions do
    defaults [:destroy, create: [:code, :shelved], update: [:code]]

    read :every, primary?: true

    read :open do
      argument :shelved, :boolean, allow_nil?: false
      filter expr(shelved == ^arg(:shelved))
    end

    read :index do
      argument :search, :string
      pagination keyset?: true, offset?: true, default_limit: 25, countable: :by_default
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
    attribute :shelved, :boolean, allow_nil?: false, default: false, public?: true
  end
end

defmodule Example.Test.OpenedRowsLive.Quick do
  @moduledoc """
  The page over `Example.Test.OpenedRows`, routed only in the test build —
  see the `:test_routes` block in `ExampleWeb.Router`.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.OpenedRows,
    list: [fields: [:code]],
    details: [fields: [:code], default_action: :open]
end

defmodule Example.Test.OpenedRowsLive.Primary do
  @moduledoc """
  A page over `Example.Test.OpenedRows` that names no details read, routed
  only in the test build.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.OpenedRows,
    list: [fields: [:code]],
    details: [fields: [:code]]
end
