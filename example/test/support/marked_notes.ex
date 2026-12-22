defmodule Example.Test.MarkedNotes.Domain do
  @moduledoc "Holds the resource whose form edits a union."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule Example.Test.MarkedNotes.Tag do
  @moduledoc "A tag: the embed one member of a note's mark holds."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    attribute :text, :string, public?: true
  end
end

defmodule Example.Test.MarkedNotes do
  @moduledoc """
  A note whose `:mark` is a union of two members, a tag (an embed) and a
  plain word, and the page over it, routed only in the test build.
  AshPhoenix calls a union sub-form's updater again on every change of the
  form.

  In ETS rather than Postgres: nothing here is about what lands in a table.
  """
  use Ash.Resource,
    domain: Example.Test.MarkedNotes.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  actions do
    defaults [:read, create: [:code, :mark]]

    update :update do
      primary? true
      require_atomic? false
      accept [:code, :mark]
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

    attribute :mark, :union,
      public?: true,
      constraints: [
        types: [tag: [type: Example.Test.MarkedNotes.Tag], word: [type: :string]]
      ]
  end
end

defmodule Example.Test.MarkedNotesLive.Quick do
  @moduledoc """
  The page over `Example.Test.MarkedNotes`, routed only in the test build —
  see the `:test_routes` block in `ExampleWeb.Router`.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.MarkedNotes,
    list: [fields: [:code]],
    details: [fields: [:code]]
end
