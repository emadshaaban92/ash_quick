defmodule Example.Catalog.Category do
  @moduledoc """
  A self-referencing tree with one image.

  Two things here that `Brand` does not have. The `:parent` relationship is what
  a BelongsTo dropdown is rendered from — and what makes the resource its own
  dropdown destination, so its lookup action has to satisfy the contract for a
  page other than its own. And `:image` is an `:attachment` declared
  `visibility: :private`, which is the other half of the key-prefix pair the
  presign tests assert. `:documents` is its array counterpart: a list of
  attachments that an update form appends to and removes from.
  """

  use Ash.Resource,
    domain: Example.Catalog,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshQuick],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "categories"
    repo Example.Repo

    references do
      reference :parent, on_delete: :restrict, on_update: :restrict
      reference :inserted_by, on_delete: :restrict, on_update: :restrict
      reference :updated_by, on_delete: :restrict, on_update: :restrict
    end
  end

  resource do
    plural_name :categories
  end

  code_interface do
    define :create
    define :read_all, action: :read
    define :update
  end

  actions do
    default_accept [:code, :name, :image, :documents, :parent_id]
    defaults [:create, :read, :update, :destroy]

    # A create that also creates its children through `manage_relationship`.
    # Each child's attachments are in a sub-form for another changeset, so this
    # is the shape that tests the attachment key check on nested forms.
    create :create_with_children do
      accept [:code, :name]
      argument :children, {:array, :map}, allow_nil?: true, default: []
      change manage_relationship(:children, type: :create)
    end

    read :index do
      argument :search, :string

      prepare Example.Catalog.Preparations.CategoriesSearch
      prepare build(sort: [name: :asc])

      pagination do
        keyset? true
        offset? true
        default_limit 20
        countable :by_default
      end
    end
  end

  policies do
    policy action_type([:create, :update, :destroy]) do
      authorize_if Example.Checks.ActorCanWrite
    end

    policy action_type(:read) do
      authorize_if actor_present()
    end
  end

  ash_quick do
    activation do
      enabled? true
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :code, :string, allow_nil?: false, public?: true
    attribute :name, :string, allow_nil?: false, public?: true

    # Private, so the object is served through a signed URL and its key is under
    # `private/categories/`.
    attribute :image, :attachment,
      public?: true,
      allow_nil?: true,
      constraints: [visibility: :private, accepts: [:image], max_size_mb: 10]

    # A plain array of attachments, not wrapped in an embed like
    # `Product.images`. Nothing on the page posts its value, so the form holds
    # it on the server: an upload adds to it and a file is removed by position.
    # The field is private, so a key that came from anywhere but the server
    # would get a signed URL handed out for it.
    attribute :documents, {:array, :attachment},
      public?: true,
      allow_nil?: true,
      default: [],
      constraints: [items: [visibility: :private, accepts: [:image, :document], max_size_mb: 10]]
  end

  relationships do
    belongs_to :parent, __MODULE__ do
      public? true
      allow_nil? true
    end

    has_many :children, __MODULE__ do
      public? true
      destination_attribute :parent_id
    end
  end

  identities do
    identity :code, [:code]
  end
end
