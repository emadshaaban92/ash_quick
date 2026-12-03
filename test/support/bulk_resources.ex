defmodule AshQuick.Test.Bulk.Domain do
  @moduledoc """
  Holds `AshQuick.Test.Bulk.Crate`, the fixture for what a page may name in
  its bulk menu.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule AshQuick.Test.Bulk.Label do
  @moduledoc "An embed carrying an upload, so an upload can sit one level down."
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :caption, :string, public?: true

    attribute :photo, AshQuick.AshTypes.Attachment,
      public?: true,
      constraints: [visibility: :public, accepts: [:image]]
  end
end

defmodule AshQuick.Test.Bulk.Tag do
  @moduledoc "An embed with no upload, which a form draws as sub-forms."
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :text, :string, public?: true
  end
end

defmodule AshQuick.Test.Bulk.Part do
  @moduledoc "A related record, which `AshQuick.Test.Bulk.Crate`'s `:repack` manages."
  use Ash.Resource,
    domain: AshQuick.Test.Bulk.Domain,
    data_layer: Ash.DataLayer.Ets

  ets do
    private? true
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
  end

  relationships do
    belongs_to :crate, AshQuick.Test.Bulk.Crate, public?: true
  end

  actions do
    defaults [:read, :destroy, create: [:name]]
  end
end

defmodule AshQuick.Test.Bulk.Crate do
  @moduledoc """
  One action of every kind a bulk menu may be asked to name: updates and
  destroys with and without input, ones that take uploads directly or inside
  an embed, ones whose form has sub-forms (a list of embeds, one embed,
  related records), a private one, and a read and a create.
  """
  use Ash.Resource,
    domain: AshQuick.Test.Bulk.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  ets do
    private? true
  end

  attributes do
    uuid_primary_key :id
    attribute :name, :string, public?: true
    attribute :labels, {:array, AshQuick.Test.Bulk.Label}, public?: true

    attribute :tags, {:array, AshQuick.Test.Bulk.Tag}, public?: true
    attribute :main_tag, AshQuick.Test.Bulk.Tag, public?: true

    attribute :mark, :union,
      public?: true,
      constraints: [types: [tag: [type: AshQuick.Test.Bulk.Tag], note: [type: :string]]]

    attribute :size, :union,
      public?: true,
      constraints: [types: [count: [type: :integer], word: [type: :string]]]
  end

  relationships do
    has_many :parts, AshQuick.Test.Bulk.Part, public?: true
  end

  actions do
    defaults [:read, :destroy, create: [:name]]

    read :index do
      argument :search, :string

      pagination do
        keyset? true
        offset? true
        default_limit 20
        countable :by_default
      end
    end

    update :rename do
      accept [:name]
    end

    update :close do
      accept []
    end

    update :attach do
      accept []

      argument :scan, AshQuick.AshTypes.Attachment,
        constraints: [visibility: :private, accepts: [:document]]
    end

    update :relabel do
      accept [:labels]
      require_atomic? false
    end

    update :retag do
      accept [:tags]
      require_atomic? false
    end

    update :retag_main do
      accept [:main_tag]
      require_atomic? false
    end

    update :remark do
      accept [:mark]
      require_atomic? false
    end

    update :resize do
      accept [:size]
      require_atomic? false
    end

    update :repack do
      accept []
      require_atomic? false
      argument :parts, {:array, :map}
      change manage_relationship(:parts, type: :create)
    end

    update :recount do
      public? false
      accept []
    end

    destroy :retire do
      argument :reason, :string, allow_nil?: false
    end
  end

  ash_quick do
    bookkeeping do
      inserted_at false
      updated_at false
      inserted_by false
      updated_by false
    end

    liveness do
      enabled? false
    end

    versioning do
      enabled? false
    end

    audit do
      enabled? false
    end
  end
end
