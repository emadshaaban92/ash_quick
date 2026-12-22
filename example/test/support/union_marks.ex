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

defmodule Example.Test.UnionMarks.Card do
  @moduledoc "A card: the embed both members of a tagged union hold, told apart by `:kind`."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    attribute :kind, :atom, public?: true, constraints: [one_of: [:a, :b]]
    attribute :text, :string, public?: true
  end
end

defmodule Example.Test.UnionMarks do
  @moduledoc """
  A note with unions, and the page over it, routed only in the test build:
  a union of a tag (an embed) and a plain word, once as a single value
  (`:mark`) and once as a list (`:marks`); the same members with the word
  first (`:word_mark`); and two members tagged by the card's `:kind`
  (`:card`).

  In ETS rather than Postgres: nothing here is about what lands in a table.
  """
  use Ash.Resource,
    domain: Example.Test.UnionMarks.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  @members [tag: [type: Example.Test.UnionMarks.Tag], word: [type: :string]]
  @word_first [word: [type: :string], tag: [type: Example.Test.UnionMarks.Tag]]
  @cards [
    a: [type: Example.Test.UnionMarks.Card, tag: :kind, tag_value: :a],
    b: [type: Example.Test.UnionMarks.Card, tag: :kind, tag_value: :b]
  ]

  actions do
    defaults [:read, create: [:code, :mark, :marks, :word_mark, :card]]

    update :update do
      primary? true
      require_atomic? false
      accept [:code, :mark, :marks, :word_mark, :card]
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
    attribute :word_mark, :union, public?: true, constraints: [types: @word_first]
    attribute :card, :union, public?: true, constraints: [types: @cards]
  end
end

defmodule Example.Test.RequiredUnionMarks do
  @moduledoc """
  A note whose two unions are required, one with a plain word first and one
  tagged, beside a required single embed, and the page over it, routed only
  in the test build.
  """
  use Ash.Resource,
    domain: Example.Test.UnionMarks.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  @word_first [word: [type: :string], tag: [type: Example.Test.UnionMarks.Tag]]
  @cards [
    a: [type: Example.Test.UnionMarks.Card, tag: :kind, tag_value: :a],
    b: [type: Example.Test.UnionMarks.Card, tag: :kind, tag_value: :b]
  ]

  actions do
    defaults [:read, create: [:code, :word_mark, :card, :note]]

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

    attribute :word_mark, :union,
      allow_nil?: false,
      public?: true,
      constraints: [types: @word_first]

    attribute :card, :union, allow_nil?: false, public?: true, constraints: [types: @cards]
    attribute :note, Example.Test.UnionMarks.Tag, allow_nil?: false, public?: true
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

defmodule Example.Test.RequiredUnionMarksLive.Quick do
  @moduledoc """
  The page over `Example.Test.RequiredUnionMarks`, routed only in the test
  build — see the `:test_routes` block in `ExampleWeb.Router`.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.RequiredUnionMarks,
    list: [fields: [:code]],
    details: [fields: [:code]]
end
