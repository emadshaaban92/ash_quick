defmodule Example.Test.TaggedUnionMarks.Line do
  @moduledoc "A line of text: one member of a tagged union whose members are different embeds."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    attribute :kind, :atom, public?: true, constraints: [one_of: [:line, :count]]
    attribute :text, :string, public?: true
  end
end

defmodule Example.Test.TaggedUnionMarks.Count do
  @moduledoc "A count: the other member of the union that holds `Example.Test.TaggedUnionMarks.Line`."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    attribute :kind, :atom, public?: true, constraints: [one_of: [:line, :count]]
    attribute :size, :integer, public?: true
  end
end

defmodule Example.Test.TaggedUnionMarks do
  @moduledoc """
  A note with tagged unions, and the page over it, routed only in the test
  build: two members tagged by `:kind` that hold different embeds
  (`:entry`), and a list of the cards of `Example.Test.UnionMarks`
  (`:cards`).

  In ETS rather than Postgres: nothing here is about what lands in a table.
  """
  use Ash.Resource,
    domain: Example.Test.UnionMarks.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  @entries [
    line: [type: Example.Test.TaggedUnionMarks.Line, tag: :kind, tag_value: :line],
    count: [type: Example.Test.TaggedUnionMarks.Count, tag: :kind, tag_value: :count]
  ]
  @cards [
    a: [type: Example.Test.UnionMarks.Card, tag: :kind, tag_value: :a],
    b: [type: Example.Test.UnionMarks.Card, tag: :kind, tag_value: :b]
  ]

  actions do
    defaults [:read, create: [:code, :entry, :cards]]

    update :update do
      primary? true
      require_atomic? false
      accept [:code, :entry, :cards]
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
    attribute :entry, :union, public?: true, constraints: [types: @entries]
    attribute :cards, {:array, :union}, public?: true, constraints: [items: [types: @cards]]
  end
end

defmodule Example.Test.TaggedUnionMarksLive.Quick do
  @moduledoc """
  The page over `Example.Test.TaggedUnionMarks`, routed only in the test
  build — see the `:test_routes` block in `ExampleWeb.Router`.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.TaggedUnionMarks,
    list: [fields: [:code]],
    details: [fields: [:code]]
end
