defmodule Example.Test.EmbedPages.Domain do
  @moduledoc "Holds the resource whose pages draw embeds with no field named."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule Example.Test.EmbedPages.Maker do
  @moduledoc "Who made a line: an embed inside an embed."
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :name, :string, public?: true
    attribute :token, :string, public?: true, sensitive?: true
  end
end

defmodule Example.Test.EmbedPages.Contact do
  @moduledoc "Who a record belongs to: one embed, with a `sensitive?` pin and an attribute kept private."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    attribute :name, :string, public?: true
    attribute :pin, :string, public?: true, sensitive?: true
    attribute :born_on, :date, public?: true
    attribute :note, :string, default: "internal"
  end
end

defmodule Example.Test.EmbedPages.Deal do
  @moduledoc "What a record was agreed at: an embed of values a page formats in the reader's locale and zone."
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :price, :money, public?: true
    attribute :rate, :decimal, public?: true
    attribute :due_on, :date, public?: true
    attribute :signed_at, :utc_datetime, public?: true
  end
end

defmodule Example.Test.EmbedPages.Terms do
  @moduledoc "More of what a record was agreed at: numbers, a time of day and a timestamp with no zone."
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :count, :integer, public?: true
    attribute :ratio, :float, public?: true
    attribute :opens_at, :time, public?: true
    attribute :logged_at, :naive_datetime, public?: true
  end
end

defmodule Example.Test.EmbedPages.Extra do
  @moduledoc "Notes on a record: a map with no declared types beside a typed number."
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :meta, :map, public?: true
    attribute :n, :integer, public?: true
  end
end

defmodule Example.Test.EmbedPages.Line do
  @moduledoc "One line of a record: a row with no primary key, a `sensitive?` pin and an embed of its own."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    attribute :name, :string, public?: true
    attribute :pin, :string, public?: true, sensitive?: true
    attribute :maker, Example.Test.EmbedPages.Maker, public?: true
  end
end

defmodule Example.Test.EmbedPages.Seat do
  @moduledoc "One seat of a record: a row with a primary key and a `sensitive?` pin."
  use Ash.Resource, data_layer: :embedded

  actions do
    defaults [:read, :destroy, create: :*, update: :*]
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
    attribute :pin, :string, public?: true, sensitive?: true
  end
end

defmodule Example.Test.EmbedPages.Tag do
  @moduledoc "What a record is tagged with: picked through a many-to-many argument."
  use Ash.Resource,
    domain: Example.Test.EmbedPages.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  actions do
    defaults [:read, create: [:name]]

    read :index do
      argument :search, :string

      pagination do
        keyset? true
        offset? true
        default_limit 250
        countable :by_default
      end
    end
  end

  ash_quick do
    display do
      label :name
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
    attribute :name, :string, allow_nil?: false, public?: true
  end
end

defmodule Example.Test.EmbedPages.Tagging do
  @moduledoc "The join between a record and its tags."
  use Ash.Resource,
    domain: Example.Test.EmbedPages.Domain,
    data_layer: Ash.DataLayer.Ets

  actions do
    defaults [:read, :destroy, create: [:record_id, :tag_id]]
  end

  relationships do
    belongs_to :record, Example.Test.EmbedPages,
      primary_key?: true,
      allow_nil?: false,
      public?: true

    belongs_to :tag, Example.Test.EmbedPages.Tag,
      primary_key?: true,
      allow_nil?: false,
      public?: true
  end
end

defmodule Example.Test.EmbedPages do
  @moduledoc """
  A record that holds one embed and two lists of embeds, and a page over it
  that names no field, routed only in the test build. Every embed has a
  `sensitive?` pin.

  `deal` is an embed of a money, a decimal, a date and a timestamp, and
  `terms` one of an integer, a float, a time and a naive datetime, and
  `extra` one of a map with no declared types beside an integer. The
  record holds each of them at the top level too, so a test can compare how
  the page draws the same value in both places. No action writes them, so
  the forms are left as they are: a test seeds them.

  The page's `adjust_form/2` draws the embeds read-only on a sealed record.

  In ETS rather than Postgres: nothing here is about what lands in a table.
  The table is shared by every test, so each one finds its rows by the codes
  it made.
  """
  require Ash.Query

  use Ash.Resource,
    domain: Example.Test.EmbedPages.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  actions do
    defaults [:read, create: :*]

    update :update do
      primary? true
      require_atomic? false
      accept :*

      argument :tag_ids, {:array, :uuid}
      change manage_relationship(:tag_ids, :tags, type: :append_and_remove)
    end

    read :index do
      argument :search, :string

      prepare fn query, _context ->
        case Ash.Query.get_argument(query, :search) do
          blank when blank in [nil, ""] -> query
          search -> Ash.Query.filter(query, code == ^search)
        end
      end

      pagination do
        keyset? true
        offset? true
        default_limit 250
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
    attribute :sealed, :boolean, default: false, public?: true
    attribute :contact, Example.Test.EmbedPages.Contact, public?: true
    attribute :lines, {:array, Example.Test.EmbedPages.Line}, public?: true, default: []
    attribute :seats, {:array, Example.Test.EmbedPages.Seat}, public?: true, default: []
    attribute :deal, Example.Test.EmbedPages.Deal, public?: true, writable?: false
    attribute :price, :money, public?: true, writable?: false
    attribute :rate, :decimal, public?: true, writable?: false
    attribute :due_on, :date, public?: true, writable?: false
    attribute :signed_at, :utc_datetime, public?: true, writable?: false
    attribute :terms, Example.Test.EmbedPages.Terms, public?: true, writable?: false
    attribute :extra, Example.Test.EmbedPages.Extra, public?: true, writable?: false
    attribute :count, :integer, public?: true, writable?: false
    attribute :ratio, :float, public?: true, writable?: false
    attribute :opens_at, :time, public?: true, writable?: false
    attribute :logged_at, :naive_datetime, public?: true, writable?: false
  end

  relationships do
    many_to_many :tags, Example.Test.EmbedPages.Tag do
      through Example.Test.EmbedPages.Tagging
      source_attribute_on_join_resource :record_id
      destination_attribute_on_join_resource :tag_id
      public? true
    end
  end
end

defmodule Example.Test.EmbedPagesLive.Quick do
  @moduledoc """
  The page over `Example.Test.EmbedPages`, routed only in the test build —
  see the `:test_routes` block in `ExampleWeb.Router`. It names no field, so
  its list and details pages show every attribute.
  """
  use AshQuick.LiveView.QuickView, resource: Example.Test.EmbedPages

  alias AshQuick.FormState

  defp adjust_form(%{action: %{name: :update}} = state, _options) do
    sealed? = FormState.value(state, :sealed) == true

    state
    |> FormState.disable(:contact, sealed?)
    |> FormState.disable(:lines, sealed?)
    |> FormState.disable(:seats, sealed?)
  end

  defp adjust_form(state, _options), do: state
end
