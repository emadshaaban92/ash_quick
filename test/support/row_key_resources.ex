defmodule AshQuick.Test.RowKeys.Domain do
  @moduledoc """
  Holds the fixtures below, which are never read: only the forms a QuickView
  would build over them are checked.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule AshQuick.Test.RowKeys.Quiet do
  @moduledoc "The `ash_quick` sections every fixture below turns off."
  defmacro __using__(_opts) do
    quote do
      ash_quick do
        bookkeeping do
          inserted_at false
          updated_at false
          inserted_by false
          updated_by false
        end

        versioning do
          enabled? false
        end

        audit do
          enabled? false
        end

        liveness do
          enabled? false
        end
      end
    end
  end
end

defmodule AshQuick.Test.RowKeys.Seat do
  @moduledoc """
  Keyed by `(seats_id, seat)`, where the parent's id is not public: a row
  posts `:seat` alone.
  """
  use Ash.Resource, domain: AshQuick.Test.RowKeys.Domain, data_layer: Ash.DataLayer.Ets

  attributes do
    attribute :seat, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :note, :string, public?: true
  end

  relationships do
    belongs_to :seats, AshQuick.Test.RowKeys.Seats,
      primary_key?: true,
      allow_nil?: false,
      attribute_public?: false
  end

  actions do
    defaults [:read, :destroy, create: [:seat, :note], update: [:note]]
  end
end

defmodule AshQuick.Test.RowKeys.Seats do
  @moduledoc """
  Edits stored `Seat` rows on `:update`, and only adds them on `:create`.
  """
  use Ash.Resource,
    domain: AshQuick.Test.RowKeys.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  use AshQuick.Test.RowKeys.Quiet

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    has_many :seats, AshQuick.Test.RowKeys.Seat, public?: true
  end

  actions do
    defaults [:read]

    create :create do
      accept [:name]
      argument :seats, {:array, :map}
      change manage_relationship(:seats, type: :create)
    end

    update :update do
      require_atomic? false
      accept [:name]
      argument :seats, {:array, :map}
      change manage_relationship(:seats, type: :direct_control)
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
end

defmodule AshQuick.Test.RowKeys.AddedSeats do
  @moduledoc """
  Never edits a stored `Seat` row: `:create` has none to edit, even with
  `direct_control`, and `:add_seats` only adds rows.
  """
  use Ash.Resource,
    domain: AshQuick.Test.RowKeys.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  use AshQuick.Test.RowKeys.Quiet

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    has_many :seats, AshQuick.Test.RowKeys.Seat,
      public?: true,
      destination_attribute: :seats_id
  end

  actions do
    defaults [:read]

    create :create do
      accept [:name]
      argument :seats, {:array, :map}
      change manage_relationship(:seats, type: :direct_control)
    end

    update :add_seats do
      require_atomic? false
      argument :seats, {:array, :map}
      change manage_relationship(:seats, type: :create)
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
end

defmodule AshQuick.Test.RowKeys.Part do
  @moduledoc "Keyed by an id that is not public."
  use Ash.Resource, domain: AshQuick.Test.RowKeys.Domain, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key :id, public?: false
    attribute :label, :string, public?: true
  end

  relationships do
    belongs_to :row, AshQuick.Test.RowKeys.Row, public?: true
  end

  actions do
    defaults [:read, :destroy, create: [:label], update: [:label]]
  end
end

defmodule AshQuick.Test.RowKeys.Row do
  @moduledoc "Keyed by a public id, and edits its own `Part` rows."
  use Ash.Resource, domain: AshQuick.Test.RowKeys.Domain, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key :id, public?: true
    attribute :name, :string, public?: true
  end

  relationships do
    belongs_to :nest, AshQuick.Test.RowKeys.Nest, public?: true
    has_many :parts, AshQuick.Test.RowKeys.Part, public?: true
  end

  actions do
    defaults [:read, :destroy, create: [:name]]

    update :update do
      primary? true
      require_atomic? false
      accept [:name]
      argument :parts, {:array, :map}
      change manage_relationship(:parts, type: :direct_control)
    end
  end
end

defmodule AshQuick.Test.RowKeys.Nest do
  @moduledoc """
  Edits stored `Row` rows, which have a public key, and through each one its
  `Part` rows, which do not.
  """
  use Ash.Resource,
    domain: AshQuick.Test.RowKeys.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  use AshQuick.Test.RowKeys.Quiet

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    has_many :rows, AshQuick.Test.RowKeys.Row, public?: true
  end

  actions do
    defaults [:read, create: [:name]]

    update :update do
      require_atomic? false
      accept [:name]
      argument :rows, {:array, :map}
      change manage_relationship(:rows, type: :direct_control)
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
end

defmodule AshQuick.Test.RowKeys.Member do
  @moduledoc "Keyed by `(team, seat)`, both public."
  use Ash.Resource, domain: AshQuick.Test.RowKeys.Domain, data_layer: Ash.DataLayer.Ets

  attributes do
    attribute :team, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :seat, :string, primary_key?: true, allow_nil?: false, public?: true
    attribute :note, :string, public?: true
  end

  relationships do
    belongs_to :team_rows, AshQuick.Test.RowKeys.Team, public?: true
  end

  actions do
    defaults [:read, :destroy, create: [:team, :seat, :note], update: [:note]]
  end
end

defmodule AshQuick.Test.RowKeys.Team do
  @moduledoc "Edits stored `Member` rows, whose key is all public."
  use Ash.Resource,
    domain: AshQuick.Test.RowKeys.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  use AshQuick.Test.RowKeys.Quiet

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    has_many :members, AshQuick.Test.RowKeys.Member,
      public?: true,
      destination_attribute: :team_rows_id
  end

  actions do
    defaults [:read, create: [:name]]

    update :update do
      require_atomic? false
      accept [:name]
      argument :members, {:array, :map}
      change manage_relationship(:members, type: :direct_control)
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
end

defmodule AshQuick.Test.RowKeys.Lamp do
  @moduledoc "Keyed by an id that is not public, one per `Desk`."
  use Ash.Resource, domain: AshQuick.Test.RowKeys.Domain, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key :id, public?: false
    attribute :colour, :string, public?: true
  end

  relationships do
    belongs_to :desk, AshQuick.Test.RowKeys.Desk, public?: true
  end

  actions do
    defaults [:read, :destroy, create: [:colour], update: [:colour]]
  end
end

defmodule AshQuick.Test.RowKeys.Desk do
  @moduledoc "Edits its stored `Lamp`, a single related record."
  use Ash.Resource,
    domain: AshQuick.Test.RowKeys.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  use AshQuick.Test.RowKeys.Quiet

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    has_one :lamp, AshQuick.Test.RowKeys.Lamp, public?: true
  end

  actions do
    defaults [:read, create: [:name]]

    update :update do
      require_atomic? false
      accept [:name]
      argument :lamp, :map
      change manage_relationship(:lamp, type: :direct_control)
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
end

defmodule AshQuick.Test.RowKeys.Book do
  @moduledoc "Keyed by an id that is not public."
  use Ash.Resource, domain: AshQuick.Test.RowKeys.Domain, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key :id, public?: false
    attribute :title, :string, public?: true
  end

  relationships do
    belongs_to :tier, AshQuick.Test.RowKeys.Tier, public?: true
  end

  actions do
    defaults [:read, :destroy, create: [:title], update: [:title]]
  end
end

defmodule AshQuick.Test.RowKeys.Tier do
  @moduledoc """
  Keyed by a public id. A new tier takes its `Book` rows with
  `direct_control`, and a stored one only adds them, so no stored book is
  ever edited.
  """
  use Ash.Resource, domain: AshQuick.Test.RowKeys.Domain, data_layer: Ash.DataLayer.Ets

  attributes do
    uuid_primary_key :id
    attribute :label, :string, public?: true
  end

  relationships do
    belongs_to :shelf, AshQuick.Test.RowKeys.Shelf, public?: true
    has_many :books, AshQuick.Test.RowKeys.Book, public?: true
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:label]
      argument :books, {:array, :map}
      change manage_relationship(:books, type: :direct_control)
    end

    update :update do
      primary? true
      require_atomic? false
      accept [:label]
      argument :books, {:array, :map}
      change manage_relationship(:books, type: :create)
    end
  end
end

defmodule AshQuick.Test.RowKeys.Shelf do
  @moduledoc "Edits stored `Tier` rows, and adds new ones."
  use Ash.Resource,
    domain: AshQuick.Test.RowKeys.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  use AshQuick.Test.RowKeys.Quiet

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    has_many :tiers, AshQuick.Test.RowKeys.Tier, public?: true
  end

  actions do
    defaults [:read, create: [:name]]

    update :update do
      require_atomic? false
      accept [:name]
      argument :tiers, {:array, :map}
      change manage_relationship(:tiers, type: :direct_control)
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
end
