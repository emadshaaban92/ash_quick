defmodule Example.Uploads.FileObject do
  @moduledoc """
  One row per storage key: where that object currently is.

  The row exists from **presign**, not from save. Uploads are `auto_upload:
  true`, so bytes land as soon as a file is picked — an object the host heard
  about only at save would be one it never heard of for every abandoned form.
  That is why `resource_id` is nullable: a create form has no record to point
  at yet, and the link is stamped again when the record is saved.

  `key` is the serving key and is unique, because "the row for key K" has to be
  exactly one row. The bytes live at `Example.Uploads.Quarantine.key/1` of it
  until something calls `release!/1`.

  `accepts` and `max_bytes` are copied off the field at presign because they
  cannot be recovered later: a key alone does not say which Ash type constraint
  produced it.

  Writes come from the storage seam with authorization off — the object arrives
  before anything has decided whether the actor may save the record — so the
  policies here can stay closed.
  """

  use Ash.Resource,
    domain: Example.Uploads,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshQuick],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "file_objects"
    repo Example.Repo

    references do
      reference :actor, on_delete: :nilify, on_update: :update
      reference :referenced_by, on_delete: :nilify, on_update: :update
    end

    custom_indexes do
      index [:state]
      index [:referenced_at]
    end
  end

  resource do
    plural_name :file_objects
  end

  code_interface do
    define :take_custody, action: :take_custody
    define :release, action: :release
    define :reject, action: :reject
    define :reference, action: :reference
    define :by_keys, action: :by_keys, args: [:keys]
  end

  # Every write after custody is made by the pipeline with `authorize?: false`.
  # `public? false` keeps those actions off this read-only page, which would
  # otherwise offer each as a button to a route it does not serve.
  actions do
    defaults [:read]

    destroy :destroy do
      public? false
    end

    read :index do
      argument :search, :string

      prepare Example.Uploads.Preparations.FileObjectsSearch
      prepare build(sort: [id: :desc])

      pagination do
        keyset? true
        offset? true
        default_limit 20
        countable :by_default
      end
    end

    read :by_keys do
      argument :keys, {:array, :string}, allow_nil?: false

      filter expr(key in ^arg(:keys))
    end

    # An upsert, because the same key may be presented twice. The state is left
    # alone the second time: a key that is already settled (released or
    # rejected) must not go back to processing.
    create :take_custody do
      upsert? true
      upsert_identity :unique_key

      upsert_fields [
        :source,
        :accepts,
        :max_bytes,
        :content_type,
        :byte_size,
        :original_filename,
        :resource_name,
        :resource_id,
        :actor_id,
        :updated_at
      ]

      accept [
        :key,
        :source,
        :accepts,
        :max_bytes,
        :content_type,
        :byte_size,
        :original_filename,
        :resource_name,
        :resource_id,
        :actor_id
      ]
    end

    update :release do
      public? false
      accept []

      change set_attribute(:state, :ready)
    end

    update :reject do
      public? false
      accept []

      change set_attribute(:state, :rejected)
    end

    # Stamped when a saved record first names this key, with whoever saved it.
    # Not refreshed on a later save: the question is whether the key was ever
    # attached to anything.
    update :reference do
      public? false
      accept [:resource_name, :resource_id]

      require_atomic? false

      change fn changeset, context ->
        case Ash.Changeset.get_data(changeset, :referenced_at) do
          nil ->
            changeset
            |> Ash.Changeset.force_change_attribute(:referenced_at, DateTime.utc_now())
            |> Ash.Changeset.force_change_attribute(:referenced_by_id, actor_id(context.actor))

          _already ->
            changeset
        end
      end
    end
  end

  policies do
    # `public? false` keeps these actions off the page but authorizes nothing.
    # Without this policy an admin calling `FileObject.reference/3` could stamp
    # `referenced_at`, which the pipeline treats as final.
    policy action([:release, :reject, :reference, :destroy]) do
      forbid_if always()
    end

    # The pipeline takes and settles custody with `authorize?: false`.
    policy action_type([:create, :update, :destroy]) do
      authorize_if Example.Checks.ActorIsAdmin
    end

    policy action_type(:read) do
      authorize_if actor_present()
    end
  end

  ash_quick do
    display do
      label :key
    end

    # Operational state a person reads and never writes.
    versioning do
      enabled? false
    end

    bookkeeping do
      # `:actor` already records who handed the object over, and custody is
      # often taken with no actor, which `allow_nil? false` actor columns would
      # refuse.
      inserted_by false
      updated_by false
    end
  end

  attributes do
    uuid_v7_primary_key :id

    # The serving key, never the quarantine key.
    attribute :key, :string, allow_nil?: false, public?: true

    attribute :state, :atom,
      allow_nil?: false,
      public?: true,
      default: :processing,
      constraints: [one_of: [:processing, :ready, :rejected]]

    attribute :source, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:upload_form]]

    attribute :accepts, {:array, :atom},
      allow_nil?: true,
      public?: true,
      constraints: [items: [one_of: [:image, :video, :document]]]

    attribute :max_bytes, :integer, allow_nil?: true, public?: true, constraints: [min: 0]

    attribute :content_type, :string, allow_nil?: true, public?: true
    attribute :byte_size, :integer, allow_nil?: true, public?: true, constraints: [min: 0]

    attribute :original_filename, :string, allow_nil?: true, public?: true

    # A hint only. It goes stale when the record's attachment is replaced: the
    # record's key is the source of truth. It cannot be a foreign key, because
    # any resource with an attachment field can be named here.
    attribute :resource_name, :atom, allow_nil?: true, public?: true
    attribute :resource_id, :uuid, allow_nil?: true, public?: true

    # Set when a saved record first referenced this key. Nil means an abandoned
    # upload.
    attribute :referenced_at, :utc_datetime_usec, allow_nil?: true, public?: true
  end

  relationships do
    # Nullable: an object can arrive with no actor.
    belongs_to :actor, Example.Accounts.User do
      domain Example.Accounts
      public? true
      allow_nil? true
    end

    # Who saved the record that first referenced this key. Nullable, because a
    # record can be saved with no actor.
    belongs_to :referenced_by, Example.Accounts.User do
      domain Example.Accounts
      public? true
      allow_nil? true
    end
  end

  calculations do
    calculate :display_name, :string, expr(key)
    calculate :actor_name, :string, expr(actor.name)
  end

  identities do
    identity :unique_key, [:key]
  end

  defp actor_id(%{id: id}), do: id
  defp actor_id(_no_actor), do: nil
end
