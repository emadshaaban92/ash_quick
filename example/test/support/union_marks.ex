defmodule Example.Test.UnionMarks.Domain do
  @moduledoc "Holds the resource whose form edits unions."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule Example.Test.UnionMarks.Tag do
  @moduledoc "A tag: the embed the first member of each union holds."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    attribute :text, :string, public?: true
  end
end

defmodule Example.Test.UnionMarks do
  @moduledoc """
  A note with a union of two members, a tag (an embed) and a plain word, once
  as a single value (`:mark`) and once as a list (`:marks`), and the page over
  it, routed only in the test build.

  In ETS rather than Postgres: nothing here is about what lands in a table.
  """
  use Ash.Resource,
    domain: Example.Test.UnionMarks.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  @members [tag: [type: Example.Test.UnionMarks.Tag], word: [type: :string]]

  actions do
    defaults [:read, create: [:code, :mark, :marks]]

    update :update do
      primary? true
      require_atomic? false
      accept [:code, :mark, :marks]
    end

    read :index do
      argument :search, :string

      pagination do
        keyset? true
        offset? true
        default_limit 20
        countable :by_default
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
    attribute :mark, :union, public?: true, constraints: [types: @members]
    attribute :marks, {:array, :union}, public?: true, constraints: [items: [types: @members]]
  end
end

defmodule Example.Test.UnionMarksLive.Quick do
  @moduledoc """
  The page over `Example.Test.UnionMarks`, routed only in the test build —
  see the `:test_routes` block in `ExampleWeb.Router`.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.UnionMarks,
    list: [fields: [:code]],
    details: [fields: [:code]]
end
