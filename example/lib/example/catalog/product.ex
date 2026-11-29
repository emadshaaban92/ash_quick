defmodule Example.Catalog.Product do
  @moduledoc """
  The resource the list, form and details pages are worth looking at over.

  Between them its fields cover most of what a QuickView has to render: two
  BelongsTo dropdowns, a `Money` column, long text, an array of atoms, and an
  array of embedded attachments with an upload behind each one.
  """

  use Ash.Resource,
    domain: Example.Catalog,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshQuick],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "products"
    repo Example.Repo

    references do
      reference :store, on_delete: :restrict, on_update: :restrict
      reference :brand, on_delete: :restrict, on_update: :restrict
      reference :category, on_delete: :restrict, on_update: :restrict
      reference :inserted_by, on_delete: :restrict, on_update: :restrict
      reference :updated_by, on_delete: :restrict, on_update: :restrict
    end
  end

  resource do
    plural_name :products
  end

  code_interface do
    define :create
    define :read_all, action: :read
    define :update
    define :reprice, args: [:price]
  end

  actions do
    default_accept [
      :sku,
      :name,
      :description,
      :price,
      :tags,
      :images,
      :brand_id,
      :category_id,
      :store_id
    ]

    defaults [:read, :destroy]

    # `:labels` takes names. A name that matches a label relates it, and any
    # other is created, so the form's picker offers to add a new name to an
    # actor who may create a label (`Example.Catalog.Label`).
    create :create do
      primary? true
      argument :labels, {:array, :string}

      change manage_relationship(:labels,
               type: :append_and_remove,
               value_is_key: :name,
               on_no_match: :create
             )
    end

    update :update do
      primary? true
      require_atomic? false
      argument :labels, {:array, :string}

      change manage_relationship(:labels,
               type: :append_and_remove,
               value_is_key: :name,
               on_no_match: :create
             )
    end

    read :index do
      argument :search, :string

      prepare Example.Catalog.Preparations.ProductsSearch
      prepare build(sort: [name: :asc])

      pagination do
        keyset? true
        offset? true
        default_limit 20
        countable :by_default
      end
    end

    # A second create action. `quick_view/3` serves no `/<action>` route, so
    # `?action=quick_add` on the create path is the only way to reach it. That
    # is why a canonical URL may correct the query but never the path.
    create :quick_add do
      accept [:sku, :name, :price, :brand_id, :category_id]
    end

    # A named update, so a QuickView has a row action to offer and the audit
    # trail records "reprice", not "update".
    update :reprice do
      # Without `accept []` the action would use `default_accept`, and its form
      # would offer every field of the generic update.
      accept []
      argument :price, :money, allow_nil?: false

      require_atomic? false

      change set_attribute(:price, arg(:price))

      # Checked against the row, so a bulk reprice form cannot check it while
      # the price is typed. One inactive row refuses the whole run.
      validate fn changeset, _context ->
        if changeset.data.active,
          do: :ok,
          else: {:error, "Only an active product can be repriced."}
      end

      change fn changeset, context ->
        Ash.Changeset.after_action(changeset, fn changeset, product ->
          Example.Catalog.PriceChange.create(
            %{
              product_id: product.id,
              from_price: changeset.data.price,
              to_price: product.price
            },
            actor: context.actor,
            authorize?: false
          )

          {:ok, product}
        end)
      end
    end

    # Uploads that are added after the images already stored. The action folds
    # them into `:images` itself. A form that filled the argument with the
    # stored images would attach each of them a second time.
    update :add_images do
      accept []

      argument :new_images, {:array, :attachment},
        allow_nil?: false,
        constraints: [items: [visibility: :public, accepts: [:image], max_size_mb: 10]]

      require_atomic? false

      change fn changeset, _context ->
        added =
          changeset
          |> Ash.Changeset.get_argument(:new_images)
          |> List.wrap()
          |> Enum.map(&%{attachment: &1})

        Ash.Changeset.change_attribute(changeset, :images, (changeset.data.images || []) ++ added)
      end
    end

    # For the app's own code, never for a page: `public?: false` marks an action
    # internal in Ash. It takes no input, so a QuickView that only looked at its
    # type would offer it on every row and in the bulk menu.
    update :reindex do
      public? false
      accept []
    end
  end

  policies do
    # The policy Ash documents for internal actions. It lets every call through,
    # so only `public?` keeps a visitor from running `:reindex` by name.
    bypass private_action?() do
      authorize_if always()
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if Example.Checks.ActorCanWrite
    end

    # Policies are ANDed, so this narrows the one above: only an admin sets a
    # price, through either action. Without it an editor denied the field on the
    # update form could use this action instead.
    policy action(:reprice) do
      authorize_if Example.Checks.ActorIsAdmin
    end

    policy action_type(:read) do
      authorize_if actor_present()
    end
  end

  ash_quick do
    # Help under form inputs. `:sku`'s description is for the API's readers and
    # is never drawn. Only the update form shows help under it.
    labels do
      help :price, "Before tax."
      help :price, "The new price, before tax.", action: :reprice
      help :sku, "Changing it breaks the labels already printed.", action: :update
      help :brand, "Who makes it, as printed on the box."
    end

    activation do
      enabled? true
    end

    read_only_fields do
      # An editor's update form has no Price input, and
      # `AshQuick.ReadOnlyFields.StripReadOnlyFields` drops the value from their
      # changeset if one is posted anyway, so forging it in the payload changes
      # nothing.
      #
      # `:create` is not covered: price is `allow_nil? false`, so an editor who
      # could not set one could not add a product.
      read_only :price, writable_if: Example.Checks.RoleIsAdminOnly, on: [:update]
    end
  end

  # Attribute strategy with `global? true`. A reader with a store sees that
  # store's products only. A reader without one (platform staff) sees every
  # store's. That is what `global?` allows, and why a tenant is optional on
  # `Example.Scope`.
  multitenancy do
    strategy :attribute
    attribute :store_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    # Written for the API's readers; no form draws it.
    attribute :sku, :string,
      allow_nil?: false,
      public?: true,
      description: "Your own stock code. Unique within a store."

    attribute :name, :string, allow_nil?: false, public?: true

    # `:text` renders as a textarea on the form and is truncated in the list.
    attribute :description, :text, allow_nil?: true, public?: true

    # Written for the API's readers. The `help` entries above are for the form.
    attribute :price, :money do
      allow_nil? false
      public? true
      description "Stored in minor units, converted by ex_money."
      constraints ex_money_opts: [default_currency: :USD, only: [:USD, :EUR]]
    end

    attribute :tags, {:array, :atom},
      allow_nil?: true,
      public?: true,
      default: [],
      constraints: [items: [one_of: [:new, :sale, :clearance, :staff_pick]]]

    attribute :images, {:array, Example.Catalog.ProductImage},
      allow_nil?: true,
      public?: true,
      default: []
  end

  relationships do
    belongs_to :brand, Example.Catalog.Brand do
      public? true
      allow_nil? false
    end

    belongs_to :category, Example.Catalog.Category do
      public? true
      allow_nil? false
    end

    # Nullable: a product without a store belongs to the platform.
    belongs_to :store, Example.Catalog.Store do
      public? true
      allow_nil? true
    end

    many_to_many :labels, Example.Catalog.Label do
      through Example.Catalog.ProductLabel
      source_attribute_on_join_resource :product_id
      destination_attribute_on_join_resource :label_id
      public? true
    end

    has_many :price_changes, Example.Catalog.PriceChange do
      public? true
      sort id: :desc
    end
  end

  identities do
    # Multitenancy widens this to `(store_id, sku)`, so two shops may each have
    # an `SKU-1`. `nils_distinct? false` keeps the platform's own products (null
    # `store_id`) unique too: Postgres treats NULLs as distinct by default, so
    # without it the unique index would enforce nothing for those rows.
    identity :sku, [:sku] do
      nils_distinct? false
    end
  end
end
