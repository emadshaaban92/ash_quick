defmodule AshQuick do
  @moduledoc """
  The Ash resource extension that turns on AshQuick's features.

      use Ash.Resource, extensions: [AshQuick]

  Each feature has a section in the resource's `ash_quick` block. The
  defaults work for most resources, so many declare little or nothing. This
  page is the reference for every section.

  ## Liveness

  The extension publishes every create, update and destroy of the resource
  over PubSub, through the configured `:endpoint`. A QuickView subscribes to
  the same topics, so its pages update when a record changes. The topics come
  from `AshQuick.Topics`: `"product:<id>"` for one record and `"product"` for
  the whole resource. A multitenant resource publishes inside its tenant,
  as `"product:tenant:<t>"`. `AshQuick.Topics` has the tenant rules.

  The message is an `AshQuick.PubSub.Notice`. It names the record and the
  kind of write, and carries no data. The page reads the record again as its
  own reader.

      ash_quick do
        liveness do
          enabled? true       # the default
          prefix "products"   # defaults to the resource's short_name
          quiet [:print_letter, :download_contract]
        end
      end

    * `enabled? false` stops the publishing and leaves the resource's pages
      static. The other features stay. A QuickView is live exactly when its
      resource publishes, so the view declares nothing.
    * `prefix` is the first part of every topic. It must be unique across
      resources.
    * `quiet` lists update actions that change nothing a page shows, such as
      a print or a download.

  An update is published even when it changes no attribute of its record. A
  hook may have changed other records that a calculation or an aggregate on
  this one reads, and the page would not hear about those.

  A quiet update that changes nothing is not published. "Changes nothing"
  means no attribute or relationship changed, apart from the bookkeeping
  fields and the ones `:versioning_ignored_attributes` and
  `:versioning_ignored_relationships` name. It is decided per record in a
  bulk run. A quiet update that does change something is published like any
  other. An atomic update writes every input it accepts, so a quiet atomic
  update that accepts any input is published even when the values equal the
  row's.

  The tab that ran the action does not wait for the broadcast. It reads the
  page again when the action returns.

  ### A `pub_sub` block of your own

  A resource may still write its own `pub_sub` block. AshQuick adds its
  publications to the block and removes nothing. It sets the block's
  prefix. A publication written there fires for a quiet update too.

  To write the block, the resource also needs
  `notifiers: [Ash.Notifier.PubSub]`, which is what brings in the `pub_sub`
  macro:

      use Ash.Resource,
        extensions: [AshQuick],
        notifiers: [Ash.Notifier.PubSub]

      pub_sub do
        # Spark checks required options before AshQuick can fill this in.
        module MyAppWeb.Endpoint

        publish :deactivate, ["deactivated", :id]
      end

  ## Display

  Names the field a record is labelled by: in a picker option, a details
  header, a print file name.

      ash_quick do
        display do
          label :name
          hint :email
          path "/users"
        end
      end

  ### `label`

  An attribute, calculation or aggregate. Anything else does not compile.
  Write a calculation for a label made of several fields.

  Left out, the label is `:display_name` if the resource has that field, or
  else `:name`. A resource with neither must declare a label, or it does not
  compile.

  `AshQuick.Info.display_label/1` returns the field's name, which is what a
  query selects or loads. `AshQuick.Info.display_value/1` reads it from a
  record. `display_label/1` raises for a resource without the extension. So
  every resource AshQuick has to name needs the extension: a QuickView's
  own, and the destination of a relationship a page shows or picks from.

  ### `hint`

  Two records can share a label, like two people with the same name. `hint`
  names a second field that tells them apart. It follows the same rules as
  `label`, and `AshQuick.Info.display_hint_value/1` reads it. It is plain
  text. A blank hint is no hint, and so is one a field policy hides.

  The hint is shown:

    * in a relationship picker, under each option's label and each picked
      tag's, and beside a single pick
    * on a details or list page's link to the record, as a tooltip and in
      the link's accessible name
    * beside a person's label in the Live Users page, whose search also
      matches it, and in the impersonation banner

  A picker loads the hint with every option, so an aggregate hint costs a
  subquery each time. A picker searches through the resource's lookup
  action, so that action should also match what the hint shows.

  ### `path`

  The base path of the QuickView that serves the resource. A record's
  details page is `<path>/:id`, and `AshQuick.Nav.Info.details_path/2`
  builds it.

  Left out, the path comes from the router: the one QuickView with a details
  route that serves the resource. A resource served by two QuickViews has to
  declare which one is its own. `mix ash_quick.check` reports a resource
  that does not, and a declared path the router does not serve. A path with
  a dynamic segment, such as one inside `scope "/orgs/:org_id"`, is never
  derived, and declaring one does not compile.

  A page links a record only for a reader the nav's access control grants
  the path. The link does not ask whether the reader may read that record.
  The record's own page decides that.

  ## Labels

  A field, an action or a value is shown under its humanized name:
  `borrower_national_id` reads "Borrower National". Declare a label where
  that is not right:

      ash_quick do
        labels do
          label :borrower_national_id, "Borrower National ID"
          label :issue_bill_of_sale, "Issue Bill of Sale"
          label :status, :paid_off, "Paid Off in Full"
        end
      end

  `label name, text` labels an attribute, calculation, aggregate or
  relationship, an action, or an argument of an action. One name takes one
  label, wherever it is shown.

  `label name, value, text` labels one value of a field, in place of its
  `Ash.Type.Enum` label or its humanized name. The field must have a fixed
  set of values that includes `value`.

  A name or value the resource does not have does not compile. Neither does
  one labelled twice.

  The label is used on every page that names the field, action or value:
  list columns, details rows, form inputs, filters and their chips, row and
  bulk actions, exports, error messages, and any custom template that calls
  `AshQuick.Labels`. A QuickView's own `label:` on a `:fields` entry wins on
  that page. The label is English and is the msgid it is translated under.
  `mix ash_quick.gen.gettext` lists it in place of the humanized name.

  ### Help text

  A form shows help text under an input only where the resource declares it:

      ash_quick do
        labels do
          help :price, "Before tax"
          help :plate_number, "As on the vehicle's registration"
          help :plate_number, "As read off the plate itself", action: :inspect
        end
      end

  `name` is an attribute, a relationship, or an argument of an action.
  `help name, text` shows `text` under that input on every form that has it.
  With `action:`, only that action's form shows it, and there it wins over
  the entry without `action:`. A `belongs_to` takes its help under its own
  name or its source attribute's.

  An Ash `description` is never shown on a form. It documents the field for
  developers.

  These do not compile:

    * a name the resource does not have
    * blank text, or `false` as the text
    * an `action:` that names no action of the resource, or one whose form
      has no input for `name`
    * two entries for the same name and action, or two without an action

  Help text is plain English text and is translated like a label, under the
  same context. `mix ash_quick.gen.gettext` lists each help text a form can
  show. The input's `aria-describedby` names it, so a screen reader reads it
  with the input.

  ## Forms

  A create, an update or a destroy opens in a modal over the page it was
  opened from. An action whose form is too big for a modal can open as a
  page of its own:

      ash_quick do
        forms do
          full_page [:register, :import]
        end
      end

  The list's New button, a row's actions and a details page's buttons all
  lead to the action's URL. The page there shows the form, or the
  confirmation for an action that takes no input.

  Cancel and a successful run go back to the page the action was opened
  from, at its search, filters and page. Opened with no page before it, they
  go to the record's details page, or to the list for a create. A create
  goes on to the record it made. A destroy opened from the record it
  destroyed goes to the list.

  A bulk run of the action still opens in the modal over the list, which
  keeps the selection.

  Each name must be a public create, update or destroy of the resource.
  Anything else does not compile. `AshQuick.Info.full_page?/2` reads the
  declaration.

  ## Lookup

  Names the read action a search runs through, and the argument that takes
  the search text:

      ash_quick do
        lookup do
          action :index           # the default
          search_argument :search # the default
        end
      end

  The list page and its export read through this action. So does every
  picker that points at this resource, in a form or a filter. A QuickView
  can use another action for its own list with
  `list: [default_action: ...]`.

  The action must:

    * exist and be a read action
    * take the `search_argument`, and accept `nil` for it, which is what a
      read with no search passes
    * declare `pagination` with a `default_limit`

  An action the resource declares is checked when the resource compiles. No
  action is generated, and a resource that declares none is not checked on
  its own, because not every resource is searched. Instead, a QuickView
  checks its list action, and the resource of every picker its forms can
  show, when the QuickView compiles.

  `AshQuick.Info.lookup_action/1` and
  `AshQuick.Info.lookup_search_argument/1` read the declaration.

  ## Activation

  Declares that a record can be deactivated instead of destroyed:

      ash_quick do
        activation do
          enabled? true
        end
      end

  It is off unless declared. Declaring it adds:

    * an `:active` boolean attribute, `allow_nil? false`, default `true`
    * the `:activate` and `:deactivate` update actions that set it

  Each is added only when the resource does not define it, so a resource
  keeps its own `:active` attribute or `:deactivate` action as written.
  `:attribute`, `:activate_action` and `:deactivate_action` change the
  names.

  If your `:active` column allows `NULL` today, the migration that sets it
  `NOT NULL` fails while any row holds `NULL`. Fill those rows in first.

  With activation on:

    * an inactive row is dimmed in the list
    * an inactive record is left out of pickers, so it cannot be chosen for
      a new record
    * `:activate` or `:deactivate` is offered as a row action on the list
      and details pages, whichever fits the record's state

  `AshQuick.Info.activation?/1` says whether a resource declares it, and
  `AshQuick.Info.activation/1` returns the declaration.

  ## Versioning

  Protects every update and destroy with an optimistic lock:

      ash_quick do
        versioning do
          enabled? true      # the default
          attribute :version # the default
        end
      end

  It is on unless the resource turns it off. The resource gains an integer
  counter that starts at `1` and that no action can write. Every update and
  destroy checks that the row still has the version the caller loaded, and
  then adds one to it. If someone else changed the record in between, the
  write matches no row and fails with `Ash.Error.Changes.StaleRecord`.

  A resource that already defines the attribute keeps its own. It must be a
  lock counter, or the resource does not compile.

  ### When the lock applies

  The lock applies only when the write changes something. That is decided on
  the final write, after every `before_action` hook has run:

    * A change that a `before_action` hook makes is locked.
    * An update that changes nothing is not checked and does not bump the
      version.
    * A change to bookkeeping fields only does not count. See
      `AshQuick.Config.versioning_ignored_attributes/1`.

  The lock works for atomic and non-atomic actions, so each action keeps its
  own `require_atomic?`. An atomic update compares the values in the data
  layer. It writes every input it accepts, so a value the caller left alone,
  but that someone else has changed since, counts as a change and is locked.

  ### Limits

    * **Records nobody loaded.** A hand-built `%Post{id: id}`, or a bare
      identifier, has the counter's default and no loaded copy that could be
      stale. Its write bumps the version without the check.
    * **Hand-built records with a version.** A struct given its own version
      is checked against it, unless the version is `1`. The lock cannot tell
      `1` from the default of a struct nobody filled in. Load the record to
      have version `1` checked. On a non-atomic write the version must be an
      integer. A string raises.
    * **Upserts.** An upsert that meets an existing row writes over it. It
      neither checks nor bumps the version.
    * **Bulk writes by query.** A bulk write by query, or by
      `:atomic_batches`, that changes anything does not run atomically. Add
      `:stream` to the strategies and each row is locked in memory.

  `Ash.update_many/4` over loaded records locks each one.
  `AshQuick.Info.versioning?/1` and `AshQuick.Info.versioning_attribute/1`
  read the declaration.

  ## Bookkeeping

  Declares which of the four bookkeeping fields the resource has: when it
  was created and last written, and by whom.

      ash_quick do
        bookkeeping do
          inserted_at :inserted_at   # the default
          updated_at false           # no last-write time
          inserted_by :inserted_by   # the default
          updated_by false
        end
      end

  All four are on by default, so a resource with the full set declares
  nothing. `false` says the resource does not have the field.

  `:inserted_at` and `:updated_at` name attributes. A resource that calls
  its timestamp something else declares that name, such as
  `inserted_at :created_at`. `:inserted_by` and `:updated_by` name
  `belongs_to` relationships to the configured `:actor_resource`.

  ### What is added

    * the two timestamps, with `always_select?: true`
    * the two `belongs_to` relationships, with `writable?: false`
    * the changes that stamp the actor: `:inserted_by` on a create, and
      `:updated_by` on a create and on every update that changes something

  Each piece is added only when the resource does not have it. A resource
  that writes a timestamp, a relationship or a stamp itself keeps what it
  wrote. The stamp check looks at every action's changes, so a resource that
  stamps inside one action is not stamped twice.

  ### Your own fields

  A resource does not compile when:

    * a declared field is missing, or a field exists but is declared `false`
    * a timestamp is not `always_select?`. `timestamps()` needs
      `timestamps(always_select?: true)`. AshQuick reads the timestamps on
      pages whose field list does not name them.
    * an actor relationship points at a resource other than
      `:actor_resource`. A `belongs_to :inserted_by, Seller` is not an actor
      field, so declare `inserted_by false` and keep it.

  A hand-written actor `belongs_to` whose column is writable also does not
  compile. Add `writable?: false` to the `belongs_to` and remove any
  `attribute_writable? true`. Under `define_attribute? false`, add it to the
  attribute.

  ### When an update stamps

  An update stamps `:updated_by` only when it changes something other than
  bookkeeping fields. This is the same rule the lock uses to bump `version`.
  A print, a download or a form saved with no change names nobody as the
  writer. Ash then does not move `:updated_at` either, so `:updated_by`,
  `:updated_at` and `version` change together or not at all.

  Such a write is still authorized and audited under the actor who ran it,
  and it still needs an actor.

  The stamp is decided on the final write, like the lock:

    * A value written with `atomic_update/3` in a non-atomic action counts
      as a change, for the stamp and for the lock.
    * A global change that another extension adds after AshQuick's can write
      a value the stamp and the lock did not compare.

  The rule covers only the stamp AshQuick generates. A resource that stamps
  `:updated_by` itself stamps whenever its own change says.

  ### Who can write the actor columns

  Only the stamps. No action can accept the columns, `accept :*` leaves them
  out, and a client that sends one gets an error.

  A seed or an import that must set a writer passes that writer as the
  actor. On a create it can also call
  `Ash.Changeset.force_change_attribute/3` after `for_create`. On an update
  that changes something, the stamp runs last and names the actor, whatever
  was forced before it.

  ### The details page header

  A details page shows the declaration under its title as two lines:
  "Created by X on Y" and "Last updated by Z on W". It shows only what the
  resource declared. A resource with none of the four fields has no header.

  The second line is left out when it repeats the first: both have a
  timestamp less than a second apart, and both name the same writer, whom
  the reader can see. So a record nobody has edited reads only as created.

  The writer's label is loaded with the details record, under the actor
  resource's read policies and in the reader's tenant. A reader who may not
  read the writer sees "Last updated on Y" with no name.

  A QuickView with a custom `action_read` template draws that template
  instead, with whatever header it writes. The actor relationships are
  loaded for it too, so `AshQuick.Components.details_header/1` draws the
  same lines there.

  ## Audit

  Records what every write changed, in an audit store the application owns:

      ash_quick do
        audit do
          store MyApp.AuditLog
          exclude_actions [:refresh_availability]
        end
      end

  It is on unless the resource turns it off with `enabled? false`.
  `AshQuick.Audit.Change` is added to every create, update and destroy, and
  writes one row per record to the store. `mix igniter.install ash_quick`
  generates a store. The `:audit_resource` config names the default store,
  and `store` overrides it for one resource.

  The rules:

    * A write that fails records nothing.
    * A write with no actor is recorded with `actor_id: nil`.
    * The store itself and embedded resources are never audited.
    * `exclude_actions` lists actions that record nothing.
    * A resource that audits needs a store. It does not compile when its
      store is missing, is not a resource, or cannot take the row.

  The row is written inside the transaction of the action that produced it.
  If the store refuses the row, the write fails with an
  `AshQuick.Audit.WriteError`. So keep the store simple, with no validations
  that could fail. The store is written with `authorize?: false`, so its
  policies can refuse every other caller.

  To audit only some actions, turn the section off and add the change to
  those actions:

      update :do_something do
        change AshQuick.Audit.Change
      end

  ### Sensitive values

  A `sensitive?` attribute or argument is recorded as `"**redacted**"`. Name
  the ones to record in full:

      audit do
        record_sensitive [:masked_card_number]
      end

  ### Reads

  Reads are not recorded, except through the read actions the resource
  lists. List the ones that open a record, such as a confidential document:

      audit do
        read_actions [:open]
      end

  Every read through a listed action writes one row per record it returns,
  with `action_type: :read`, the query's arguments (redacted as above) and
  the same actor, real actor, IP, context and tenant as a write. This holds
  however the action runs: `Ash.read`, `Ash.get`, a code interface, a page,
  `Ash.stream!`, or a relationship load from another resource.

  Not recorded: a read through an action that is not listed, a read that
  returns nothing, and a `can?` check.

  The rows are written before the records are returned. If the store
  refuses them, the read fails with an `AshQuick.Audit.WriteError`. See
  `AshQuick.Audit.Preparation`.

  `read_actions` on a resource that does not audit does not compile. Neither
  does a name that is not a read action of the resource.

  ### Context

  A row's `context` keeps `action_source`, which every QuickView sets, and
  the top-level context keys the resource lists:

      audit do
        record_context [:import_batch]
      end

  A listed key is kept only when its value is an atom or a string. Every
  other key is dropped. A resource that does not audit cannot list
  `record_context`.

  ## Impersonation

  Impersonation lets a privileged actor browse the application as someone
  else. There is nothing to declare. The configured `:actor_resource` gets
  an `:impersonate` action, and no other resource does. A resource that
  writes its own `:impersonate` keeps it.

  The action writes nothing (`AshQuick.Impersonation.NoOp`), because the
  impersonation lives in the browser tab that asked for it. Running it
  through Ash does two things: the resource's policy decides who may stand
  in for whom, and the audit log records it.

  The actor resource does not compile unless:

    * it is audited, because the audit row is the only record that one
      person browsed as another
    * it has an authorizer, because without one everybody may impersonate
      anybody

  Write the policy yourself. Without a policy that allows it, nobody can
  impersonate. An application that wants impersonation also sets up the
  token, the Live Users page and its own page that starts one.

  Keep the action off QuickView's own controls. Only your own page can
  create the tab's token, so running the action from a QuickView would leave
  an audit row for an impersonation that never happened. The first line
  below hides it from the row menu and the second refuses it in the action
  modal:

      policy action(:impersonate) do
        forbid_if context_equals(:action_source, :ash_quick_list)
        forbid_if context_equals(:action_source, :ash_quick_form)
        authorize_if MyApp.Checks.ActorIsAdmin
      end

  The other parts are `AshQuick.Impersonation.Token` (the token),
  `AshQuick.BrowserSessionPresence` (the list of signed-in tabs, which can
  also end an impersonation) and `AshQuick.LiveView.BrowserSessionsLive`
  (the page that shows the list).

  ## Read-only fields

  A field that some actors may read but not write:

      ash_quick do
        read_only_fields do
          read_only :platform_roles,
            writable_if: MyApp.Checks.ActorHasPlatformRole,
            on: [:create, :update]
        end
      end

    * The field is an attribute or an argument.
    * `writable_if:` is a module that implements
      `AshQuick.ReadOnlyFields.Check`. Its `match?/2` takes the actor and
      the tenant and says whether that actor may write the field. Pass
      `{Module, opts}` to give it options. A check that raises counts as a
      refusal.
    * `on:` names the actions the entry covers. Left out, it covers every
      create, update and destroy that takes the field.
    * `description:` is free text for people who read the resource. AshQuick
      does not show it.

  For an actor the check refuses:

    * AshQuick's forms leave the field out. It is absent, not a disabled
      input.
    * The action does not write the field, whoever calls it. A value sent by
      hand is dropped without an error, and the rest of the write goes
      through.

  The field still shows on lists, details pages and exports. To hide a field
  from a reader, use a field policy. To refuse a write that sets a field,
  use an action policy with `changing_attributes/1`.

  This is not Ash's `writable?: false`, under which no action accepts the
  attribute from anyone.

  ### What the action does not write

  For a refused actor, a covered action does not write the field from the
  actor's input. It also does not write it from the action's own changes or
  the hooks they add, such as `set_attribute(:status, "draft")`. A refused
  argument never reaches a `manage_relationship` or a
  `set_attribute(:x, arg(:y))` that would use it.

  One case is not covered. A global change in the resource's `changes`
  block that writes the field in its own hook is not undone. Keep such a
  change off the covered actions with its own `on:` or `where:`.

  To let an action set the field for everyone, leave that action out of
  `on:`.

  A dropped input acts as if it was never sent:

    * A read-only argument's `default` still applies. So does an attribute's
      `default` on a create and its `update_default` on an update.
    * A required argument with no default is reported missing, so a refused
      actor cannot run that action. Give the argument a default, or leave
      the action out of `on:`.
    * The action's validations see the field as absent.

  ### Entries that do not compile

    * a field that no covered action takes as input (an accepted attribute
      or a public argument). This is most often a misspelt name.
    * an `on:` naming anything but a create, update or destroy of the
      resource that takes the field
    * an entry that covers an action another extension adds after AshQuick's
      transformer, when that action takes the field and has changes of its
      own. Leave such an action out with `on:`.
  """

  @read_only %Spark.Dsl.Entity{
    name: :read_only,
    describe: """
    Stops the actors its `writable_if:` check refuses from writing a field.
    Their forms leave the field out, and their creates, updates and destroys
    do not write it. Everyone can still read it.
    """,
    target: AshQuick.ReadOnlyFields.ReadOnlyField,
    args: [:field],
    identifier: :field,
    schema: [
      field: [
        type: :atom,
        required: true,
        doc: "The attribute or argument to keep read-only."
      ],
      writable_if: [
        type: {:spark_behaviour, AshQuick.ReadOnlyFields.Check},
        required: true,
        doc:
          "A module that implements `AshQuick.ReadOnlyFields.Check`, or `{Module, opts}`. An actor it accepts may write the field."
      ],
      on: [
        type: {:wrap_list, :atom},
        doc:
          "The actions this entry covers. Left out, it covers every create, update and destroy that takes the field."
      ],
      description: [
        type: :string,
        doc: "Free text for people who read the resource. AshQuick does not show it."
      ]
    ]
  }

  @read_only_fields %Spark.Dsl.Section{
    name: :read_only_fields,
    describe: "Fields some actors may read but not write.",
    entities: [@read_only]
  }

  @liveness %Spark.Dsl.Section{
    name: :liveness,
    describe: "How this resource's writes reach open pages.",
    schema: [
      enabled?: [
        type: :boolean,
        default: true,
        doc: "Whether writes to this resource are published."
      ],
      prefix: [
        type: :string,
        doc:
          "The first part of every topic. Defaults to the resource's `short_name`. Must be unique across resources."
      ],
      quiet: [
        type: {:wrap_list, :atom},
        default: [],
        doc:
          "Update actions that change nothing a page shows, such as a download. One of these is not published when it changes nothing. Every other update is always published."
      ]
    ]
  }

  @display %Spark.Dsl.Section{
    name: :display,
    describe: "How a record of this resource is named on pages.",
    schema: [
      label: [
        type: :atom,
        doc:
          "The attribute, calculation or aggregate a record is labelled by. Anything else does not compile. Left out, it is `:display_name` if the resource has it, or else `:name`. A resource with neither must declare one."
      ],
      hint: [
        type: :atom,
        doc:
          "An attribute, calculation or aggregate that tells two records with the same label apart. Anything else does not compile. It is plain text, shown in pickers, on links to the record, in the Live Users page and in the impersonation banner. A picker loads it with every option, so prefer an attribute or a cheap calculation."
      ],
      path: [
        type: :string,
        doc:
          "The base path of the QuickView that serves this resource. A record's details page is `<path>/:id`. Left out, it comes from the router, which works only when exactly one QuickView with a details route serves the resource."
      ]
    ]
  }

  @label %Spark.Dsl.Entity{
    name: :label,
    describe: "The label for a field, an action or an argument, or for one value of a field.",
    target: AshQuick.Labels.Label,
    args: [:name, {:optional, :value}, :label],
    examples: [
      ~s(label :borrower_national_id, "Borrower National ID"),
      ~s(label :status, :paid_off, "Paid Off in Full")
    ],
    schema: [
      name: [
        type: :atom,
        required: true,
        doc:
          "An attribute, calculation, aggregate or relationship, an action, or an argument of one of the resource's actions."
      ],
      value: [
        type: {:or, [:atom, :string]},
        doc:
          "One value of the field `name`. Given, the label is for that value. Left out, the label is for the field, action or argument."
      ],
      label: [
        type: :string,
        required: true,
        doc: "The label, in English. It is the msgid it is translated under."
      ]
    ]
  }

  @help %Spark.Dsl.Entity{
    name: :help,
    describe:
      "The help text under a field's form input, on every form that has the field or on one action's form.",
    target: AshQuick.Labels.Help,
    args: [:name, :help],
    examples: [
      ~s(help :price, "Before tax"),
      ~s(help :plate_number, "As on the vehicle's registration", action: :inspect)
    ],
    schema: [
      name: [
        type: :atom,
        required: true,
        doc: "An attribute, a relationship, or an argument of one of the resource's actions."
      ],
      help: [
        type: {:custom, AshQuick.Labels.Help, :text, []},
        required: true,
        doc: "The help text, in English. It is the msgid it is translated under."
      ],
      action: [
        type: :atom,
        doc:
          "The create, update or destroy action whose form shows this help, in place of an entry without `action:`. Left out, every form that has the field shows it."
      ]
    ]
  }

  @labels %Spark.Dsl.Section{
    name: :labels,
    describe:
      "The labels for this resource's fields, actions and values, and the help text under its form inputs.",
    entities: [@label, @help]
  }

  @activation %Spark.Dsl.Section{
    name: :activation,
    describe: "Lets a record of this resource be deactivated instead of destroyed.",
    schema: [
      enabled?: [
        type: :boolean,
        default: false,
        doc: "Whether the resource uses activation. Off by default."
      ],
      attribute: [
        type: :atom,
        default: :active,
        doc:
          "The boolean attribute holding the state. Added when the resource does not define it."
      ],
      activate_action: [
        type: :atom,
        default: :activate,
        doc:
          "The update action setting the attribute true. Added when the resource does not define it."
      ],
      deactivate_action: [
        type: :atom,
        default: :deactivate,
        doc:
          "The update action setting the attribute false. Added when the resource does not define it."
      ]
    ]
  }

  @versioning %Spark.Dsl.Section{
    name: :versioning,
    describe: "Protects updates and destroys of this resource with an optimistic lock.",
    schema: [
      enabled?: [
        type: :boolean,
        default: AshQuick.Versioning.Declaration.default_enabled?(),
        doc: "Whether the resource has the optimistic lock. On by default."
      ],
      attribute: [
        type: :atom,
        default: AshQuick.Versioning.Declaration.default_attribute(),
        doc:
          "The integer attribute that holds the counter. Added when the resource does not define it. A resource that defines it as anything but a lock counter does not compile."
      ]
    ]
  }

  @bookkeeping %Spark.Dsl.Section{
    name: :bookkeeping,
    describe: "Which bookkeeping fields this resource has.",
    schema: [
      inserted_at: [
        type: :atom,
        default: AshQuick.Bookkeeping.Declaration.default(:inserted_at),
        doc:
          "The attribute that holds the creation time, or `false` when the resource has none. Added when the resource does not define it."
      ],
      updated_at: [
        type: :atom,
        default: AshQuick.Bookkeeping.Declaration.default(:updated_at),
        doc:
          "The attribute that holds the time of the last write, or `false` when the resource has none. Added when the resource does not define it."
      ],
      inserted_by: [
        type: :atom,
        default: AshQuick.Bookkeeping.Declaration.default(:inserted_by),
        doc:
          "The relationship to the actor that created the record, or `false` when the resource has none. Added when the resource does not define it, and points at the configured `:actor_resource`. A relationship of that name to any other resource does not compile."
      ],
      updated_by: [
        type: :atom,
        default: AshQuick.Bookkeeping.Declaration.default(:updated_by),
        doc:
          "The relationship to the actor that last wrote the record, or `false` when the resource has none. Added when the resource does not define it, and points at the configured `:actor_resource`. A relationship of that name to any other resource does not compile."
      ]
    ]
  }

  @audit %Spark.Dsl.Section{
    name: :audit,
    describe:
      "Records every write to this resource, and every read through the actions it lists, in an audit log.",
    schema: [
      enabled?: [
        type: :boolean,
        default: AshQuick.Audit.Declaration.default_enabled?(),
        doc:
          "Whether every create, update and destroy of this resource is recorded in its audit store. On by default."
      ],
      store: [
        type: {:spark, Ash.Resource},
        doc:
          "The resource the audit rows are written to. Defaults to the configured `:audit_resource`. A resource with neither does not compile."
      ],
      exclude_actions: [
        type: {:list, :atom},
        default: AshQuick.Audit.Declaration.default_exclude_actions(),
        doc: "Actions that record nothing. Use it for an action that writes nothing itself."
      ],
      read_actions: [
        type: {:list, :atom},
        default: AshQuick.Audit.Declaration.default_read_actions(),
        doc:
          "Read actions that record one row for every record they return, in the same store as a write. A `can?` check and an empty result record nothing. A read whose rows cannot be written fails. See `AshQuick.Audit.Preparation`."
      ],
      record_sensitive: [
        type: {:list, :atom},
        default: AshQuick.Audit.Declaration.default_record_sensitive(),
        doc:
          "`sensitive?` attributes and arguments to record in full. Every other sensitive value is recorded as `\"**redacted**\"`."
      ],
      record_context: [
        type: {:list, :atom},
        default: AshQuick.Audit.Declaration.default_record_context(),
        doc:
          "Top-level keys of the action's context to keep in the row's `context`. `action_source` is always kept. A listed key is kept only when its value is an atom or a string. Every other key is dropped."
      ]
    ]
  }

  @lookup %Spark.Dsl.Section{
    name: :lookup,
    describe: "The read action that this resource's list, export and pickers search through.",
    schema: [
      action: [
        type: :atom,
        default: AshQuick.Lookup.Declaration.default_action(),
        doc:
          "The read action a search runs through. It must take the `search_argument` and declare `pagination` with a `default_limit`, or the resource does not compile."
      ],
      search_argument: [
        type: :atom,
        default: AshQuick.Lookup.Declaration.default_search_argument(),
        doc:
          "The argument that takes the search text. It is `nil` when there is nothing to search for."
      ]
    ]
  }

  @forms %Spark.Dsl.Section{
    name: :forms,
    describe: "How this resource's create, update and destroy actions open.",
    schema: [
      full_page: [
        type: {:list, :atom},
        default: [],
        doc:
          "The public create, update and destroy actions that open as a page of their own instead of in the action modal. Any other action does not compile."
      ]
    ]
  }

  @ash_quick %Spark.Dsl.Section{
    name: :ash_quick,
    describe: "AshQuick's settings for this resource.",
    sections: [
      @liveness,
      @display,
      @labels,
      @forms,
      @lookup,
      @activation,
      @versioning,
      @bookkeeping,
      @audit,
      @read_only_fields
    ]
  }

  # Spark names each section's module after the section. Without the prefix the
  # `labels` section's module would clash with the public `AshQuick.Labels`.
  use Spark.Dsl.Extension,
    module_prefix: AshQuick.Dsl,
    sections: [@ash_quick],
    transformers: [
      AshQuick.Audit.Transformer,
      AshQuick.Impersonation.Transformer,
      AshQuick.Activation.Transformer,
      AshQuick.Bookkeeping.Transformer,
      AshQuick.Versioning.Transformer,
      AshQuick.Display.Transformer,
      AshQuick.Labels.Transformer,
      AshQuick.ReadOnlyFields.Transformer,
      AshQuick.PubSub.Transformer,
      AshQuick.Verify.Transformer
    ]

  @doc """
  Starts AshQuick's processes, as `AshQuick.Supervisor`. Put it in your
  supervision tree after the PubSub server and before the endpoint:

      children = [
        {Phoenix.PubSub, name: MyApp.PubSub},
        AshQuick,
        MyAppWeb.Endpoint
      ]

  ## Options

    * `:pubsub_server` - The PubSub server that the list of signed-in tabs
      uses. Defaults to the one the configured `:endpoint` uses.
  """
  def child_spec(opts) do
    # Validated here, so a misspelt option fails while the host's child list is
    # built and the error names the key.
    opts = Keyword.validate!(opts, [:pubsub_server])

    %{
      id: __MODULE__,
      start: {AshQuick.Supervisor, :start_link, [opts]},
      type: :supervisor
    }
  end

  @surface_sources [:ash_quick_details, :ash_quick_list, :ash_quick_list_bulk]
  @form_source :ash_quick_form
  @browser_sessions_source :ash_quick_browser_sessions
  @form_stage_key :ash_quick_form_stage

  @doc """
  The `action_source` values AshQuick sets when it asks whether to show a
  control, one for each place that shows controls.

  A policy on one of these hides the control there. It never refuses the
  run, because every run carries `form_source/0`, a bulk run too.

      iex> AshQuick.surface_sources()
      [:ash_quick_details, :ash_quick_list, :ash_quick_list_bulk]
  """
  def surface_sources, do: @surface_sources

  @doc """
  The `action_source` on every create, update and destroy a QuickView runs,
  on one record or over a bulk selection. The audit log records it.

  It is not one of `surface_sources/0`, so a policy on those never refuses a
  run.

      iex> AshQuick.form_source()
      :ash_quick_form
  """
  def form_source, do: @form_source

  @doc """
  The `action_source` on the read that decides whose tabs a viewer sees in
  `AshQuick.LiveView.BrowserSessionsLive`.

  The page reads the actor resource as the viewer, in the viewer's tenant.
  It lists a tab only when the viewer may read both the person at the tab
  and the person the tab acts as.

  The actor resource's read policies already apply to that read. A policy on
  this source narrows the page further without changing other reads of the
  actor resource:

      policy [
        action_type(:read),
        context_equals(:action_source, :ash_quick_browser_sessions)
      ] do
        authorize_if expr(org_id == ^actor(:org_id))
      end

      iex> AshQuick.browser_sessions_source()
      :ash_quick_browser_sessions
  """
  def browser_sessions_source, do: @browser_sessions_source

  @doc """
  The context key that holds the stage of a QuickView form:
  `form_build_stage/0`, `form_validate_stage/0` or `form_submit_stage/0`.
  Read it with `form_stage/1`.

  Every changeset a QuickView form builds has it, so an action's change can
  read it when the form opens, on every `phx-change` and on the submit. A
  bulk run has `form_submit_stage/0` only, because its form never builds the
  action. No other caller sets it. A `can?/4` check and the form's nested
  forms do not have it.

      iex> AshQuick.form_stage_key()
      :ash_quick_form_stage
  """
  def form_stage_key, do: @form_stage_key

  @doc """
  The stage of a QuickView form as it opens. It happens once.

  A value a change sets on an argument or an accepted attribute at this
  stage becomes the form's first value for that input. It stays until the
  person changes it.

  This works only for an input the form shows. A value set on an input the
  actor may not write (one a `read_only` entry leaves out) is lost at the
  first `phx-change` and does not reach the run. Set such a value at
  `form_submit_stage/0`, or in a change that runs at every stage.

  An argument that the form draws as sub-forms, such as a managed
  relationship's rows, gets no rows from a change. A QuickView's
  `prefill_form/2` gives them, and its values win over a change's (see
  "Values a create form opens with" in `AshQuick.LiveView.QuickView`).

      iex> AshQuick.form_build_stage()
      :build
  """
  def form_build_stage, do: :build

  @doc """
  The stage of an open QuickView form on a `phx-change` or an upload.

      iex> AshQuick.form_validate_stage()
      :validate
  """
  def form_validate_stage, do: :validate

  @doc """
  The stage of a QuickView form that was submitted.

      iex> AshQuick.form_submit_stage()
      :submit
  """
  def form_submit_stage, do: :submit

  @doc """
  The form stage of a changeset, or of any value with a `:context`, such as
  a query: `form_build_stage/0`, `form_validate_stage/0`,
  `form_submit_stage/0`, or `nil` when no QuickView form built it.

      iex> AshQuick.form_stage(%{context: %{ash_quick_form_stage: :build}})
      :build

      iex> AshQuick.form_stage(%{context: %{}})
      nil

  This change fills in an argument when the form opens, and leaves other
  callers alone:

      def change(changeset, _opts, _context) do
        if AshQuick.form_stage(changeset) == AshQuick.form_build_stage() do
          Ash.Changeset.set_argument(changeset, :note, suggested_note(changeset))
        else
          changeset
        end
      end
  """
  def form_stage(%{context: context}) when is_map(context), do: Map.get(context, @form_stage_key)

  @doc """
  Whether `subject` comes from a `can?/4` check. Such a check asks if the
  actor may run an action and never runs it.

  `subject` is a changeset, a query or an action input, or the context given
  to a change or a validation.

      iex> AshQuick.probe?(%{context: %{action_source: :ash_quick_list}})
      true

      iex> AshQuick.probe?(%{context: %{action_source: :ash_quick_form}})
      false

  To check an action's policies, Ash builds its changeset, and that runs the
  action's changes and validations. Pages do this often. Some checks have no
  record: the bulk menu asks about each update and destroy with no row
  selected, and the list asks about `:create`. `changeset.data` is then an
  empty struct, and all its fields are `nil`. A check looks at policies
  only, so the result of a validation does not change what the page offers.

  So a validation that looks something up by the record's id runs its query
  for every check, with a `nil` id when there is no record. Move it to a
  `before_action` hook, which a check never reaches:

      destroy :destroy do
        require_atomic? false
        validate MyApp.Catalog.Category.Validations.Unused, before_action?: true
      end

  or return `:ok` for a check:

      def validate(changeset, _opts, _context) do
        if AshQuick.probe?(changeset) do
          :ok
        else
          check_unused(changeset.data.id)
        end
      end

  A run never counts as a check. A QuickView runs an action with
  `form_source/0`, and other callers set none of `surface_sources/0`.
  """
  def probe?(%{source_context: context}) when is_map(context), do: probe_context?(context)
  def probe?(%{context: context}) when is_map(context), do: probe_context?(context)

  defp probe_context?(context), do: Map.get(context, :action_source) in @surface_sources

  @doc """
  `Ash.can?/3` with a QuickView `action_source` set in the context.

  `source` is one of `surface_sources/0`. A QuickView asks through this
  before it shows a control. So a resource can write a policy for one place,
  for example to hide an action on the details page, and that policy does
  not apply to other callers such as an API. A custom QuickView template
  should call this instead of `Ash.can?/3`, so the same policies apply to
  its controls.

  Returns `false` for an action the resource does not define. The list asks
  about `:create` before it shows the New button, and a resource may have no
  such action.
  """
  def can?(target, scope, source, opts \\ []) when source in @surface_sources do
    opts =
      opts
      |> Keyword.put_new(:log_policy_breakdown?, false)
      |> Keyword.update(:context, %{action_source: source}, &Map.put(&1, :action_source, source))

    defined?(target) and Ash.can?(target, scope, opts)
  end

  defp defined?({resource, action}) when is_atom(resource) and is_atom(action) do
    not is_nil(Ash.Resource.Info.action(resource, action))
  end

  defp defined?(_target), do: true

  @doc """
  The message to show a person for the error of an action, in a flash or
  next to a form. It is the message a QuickView shows when a run fails:

    * a validation error names each field by its label (`AshQuick.Labels`)
      and says what is wrong with it, one line each
    * a refused policy gives the policy's `error_message`, or a fixed
      sentence when it has none
    * a stale record or a missing record gets a fixed sentence
    * any other error gets a sentence that gives nothing away, and the
      error goes to Tower (see the [Production guide](production.md))

  Messages go through the `:error_translator` (see the
  [Localization guide](localization.md)). A string is returned as it is.

  A host's own `handle_event/3` that runs an action can flash it:

      case Ash.update(changeset) do
        {:ok, _order} ->
          {:noreply, put_flash(socket, :info, "Order closed")}

        {:error, error} ->
          {:noreply, put_flash(socket, :error, AshQuick.error_message(error))}
      end

  Pass the action's resource as `resource` when it declares labels, so a
  field is named as its forms name it.
  """
  @spec error_message(term(), module() | nil) :: String.t()
  def error_message(error, resource \\ nil),
    do: AshQuick.LiveView.ActionErrors.user_facing_message(error, resource)
end
