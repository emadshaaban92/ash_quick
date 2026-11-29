defmodule Example.Accounts.User do
  @moduledoc """
  The application's `:actor_resource`: who every page runs as.

  Being named in `config :ash_quick, actor_resource:` has three consequences
  worth seeing in one place.

    * Every other resource's `inserted_by` / `updated_by` relationships point
      here, so this is what a details page's "Created by X" header resolves
      through.
    * AshQuick generates an `:impersonate` action on it — one actor browsing as
      another — which is why the resource carries an authorizer and an audit
      trail. The impersonation writes nothing; the audit entry is the only
      record it ever happened, and `AshQuick.Impersonation.Verifier` refuses to
      compile the resource without both.
    * The `policy action(:impersonate)` below is the whole of who may stand in
      for whom. Nothing is generated for it, because only an application knows.

  Passwords are deliberately absent: `ExampleWeb.SessionController` signs a
  demo user in by picking them from a list. Authentication is the host's
  problem and not AshQuick's, and a real one would only obscure the seams this
  app exists to show.
  """

  use Ash.Resource,
    domain: Example.Accounts,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshQuick],
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "users"
    repo Example.Repo

    references do
      reference :store, on_delete: :nilify, on_update: :update
    end
  end

  resource do
    plural_name :users
  end

  actions do
    default_accept [:name, :email, :role, :locale, :store_id]
    defaults [:create, :read, :update, :destroy]

    read :index do
      argument :search, :string

      prepare Example.Accounts.Preparations.UsersSearch
      prepare build(sort: [name: :asc])

      pagination do
        keyset? true
        offset? true
        default_limit 20
        countable :by_default
      end
    end

    read :by_email do
      argument :email, :ci_string, allow_nil?: false
      get? true

      filter expr(email == ^arg(:email))
    end
  end

  policies do
    # Only an admin may impersonate, and only from `/browser_sessions`. Starting
    # an impersonation means minting the tab's token and pushing it to the
    # browser. `AshQuick.LiveView.BrowserSessionsLive` does that and a QuickView
    # cannot. Run from a QuickView, the action would write an audit entry for an
    # impersonation that never happened. So no QuickView surface may run it.
    #
    # All three surfaces are refused. `:impersonate` takes no input, so the list
    # would also offer it as a bulk action: the `:ash_quick_list_bulk` clause
    # keeps it out of that menu. The `:ash_quick_form` clause refuses the run
    # from any modal, however it was opened, because every run is stamped with
    # that source. Without it, the audit entry for an impersonation that never
    # happened would be written once per selected row.
    #
    # Nobody impersonates themselves.
    policy action(:impersonate) do
      forbid_if context_equals(:action_source, :ash_quick_list)
      forbid_if context_equals(:action_source, :ash_quick_details)
      forbid_if context_equals(:action_source, :ash_quick_list_bulk)
      forbid_if context_equals(:action_source, :ash_quick_form)
      forbid_if expr(id == ^actor(:id))
      authorize_if Example.Checks.ActorIsAdmin
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if Example.Checks.ActorIsAdmin
    end

    # Everyone signed in can read users: every details header shows an actor's
    # name through this action.
    policy action_type(:read) do
      authorize_if actor_present()
    end

    # The Live Users page is narrower. It shows where each person is and what
    # they searched for, so a store's admin sees only their own store's people.
    # Platform staff, who belong to no store, see everyone.
    policy [
      action_type(:read),
      context_equals(:action_source, :ash_quick_browser_sessions)
    ] do
      authorize_if expr(is_nil(^actor(:store_id)))
      authorize_if expr(store_id == ^actor(:store_id))
    end
  end

  ash_quick do
    display do
      label :name
      # Names are not unique, so the email tells two people apart. It is the
      # tooltip on every link to this user, so only a reader granted `/users`
      # sees it. A field policy on `:email` would narrow that further.
      hint :email
    end

    activation do
      # Adds `:active` and the `:activate` / `:deactivate` row actions. A
      # deactivated user is dimmed in the list and not offered by any picker.
      enabled? true
    end

    bookkeeping do
      # Users are seeded and administered. The audit trail already records who
      # created one.
      inserted_by false
      updated_by false
    end

    read_only_fields do
      # Only an admin may set a role. For everyone else the field is left out of
      # the form, not only refused on submit.
      read_only :role, writable_if: Example.Checks.RoleIsAdminOnly, on: [:create, :update]
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :name, :string, allow_nil?: false, public?: true
    attribute :email, :ci_string, allow_nil?: false, public?: true

    attribute :role, :atom,
      allow_nil?: false,
      public?: true,
      default: :viewer,
      constraints: [one_of: [:admin, :editor, :viewer]]

    # The language this person's pages use. Not read-only, unlike `:role`:
    # anyone may choose their own language.
    attribute :locale, Example.Accounts.Locale,
      allow_nil?: false,
      public?: true,
      default: :en
  end

  relationships do
    # The tenant this person's actions run under. Nullable: platform staff
    # belong to no store and see every store's catalogue.
    belongs_to :store, Example.Catalog.Store do
      public? true
      allow_nil? true
    end
  end

  identities do
    identity :email, [:email]
  end
end
