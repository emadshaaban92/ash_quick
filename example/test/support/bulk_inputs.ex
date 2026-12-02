defmodule Example.Test.BulkInputs.Domain do
  @moduledoc "Holds the resources behind a page whose bulk actions take input."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule Example.Test.BulkInputs.Shelf do
  @moduledoc "Where a crate is kept, picked in the bulk form of `:shelve`."
  use Ash.Resource,
    domain: Example.Test.BulkInputs.Domain,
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

defmodule Example.Test.BulkInputs do
  @moduledoc """
  A crate whose bulk actions take inputs a single form handles in its own
  way, and the page over it:

    * `:retag` takes a tag and a `sensitive?` pin. A blank pin means
      "unchanged". The page's `adjust_form/2` says under the tag whether
      the form is for one crate, and hides the pin while the tag is
      `public`.
    * `:shelve` takes a required shelf, picked from a list. A picker shows
      its error only once it was used or the form was saved.

  In ETS rather than Postgres: nothing here is about what lands in a table.
  """
  use Ash.Resource,
    domain: Example.Test.BulkInputs.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick]

  actions do
    defaults [:read, create: [:code, :tag, :pin, :shelf_id]]

    update :retag do
      accept [:tag, :pin]
    end

    update :shelve do
      accept [:shelf_id]
    end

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

    attribute :tag, :string, public?: true
    attribute :pin, :string, public?: true, sensitive?: true
  end

  relationships do
    belongs_to :shelf, Example.Test.BulkInputs.Shelf, public?: true, allow_nil?: false
  end
end

defmodule Example.Test.BulkInputsLive.Quick do
  @moduledoc """
  The page over `Example.Test.BulkInputs`, routed only in the test build —
  see the `:test_routes` block in `ExampleWeb.Router`.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.BulkInputs,
    list: [fields: [:code, :tag, [shelf: :name]], bulk_actions: [:retag, :shelve]],
    details: [fields: [:code, :tag]]

  alias AshQuick.FormState

  defp adjust_form(%{action: %{name: :retag}} = state, _options) do
    help = if state.record.id, do: "For this crate", else: "For every selected crate"

    state
    |> FormState.put_help(:tag, help)
    |> FormState.hide(:pin, FormState.value(state, :tag) == "public")
  end

  defp adjust_form(state, _options), do: state
end
