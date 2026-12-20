---
name: ash-quick
description: "Use when working with AshQuick, the library that turns Ash resources into CRUD LiveView pages. Load it when a resource has `extensions: [AshQuick]` or an `ash_quick do` block, a module has `use AshQuick.LiveView.QuickView`, a router uses `quick_view/3`, config has `config :ash_quick`, or an update fails with `Ash.Error.Changes.StaleRecord`. Covers what the extension adds to a resource, the page options, customizing forms and pages, policies, live updates and testing."
---

# AshQuick

AshQuick has two halves:

- **The resource extension.** `extensions: [AshQuick]` gives a resource an
  optimistic lock, bookkeeping fields (who and when), an audit trail and
  PubSub publications. These change how every write behaves, even outside
  the pages.
- **QuickView.** A module with `use AshQuick.LiveView.QuickView` is a
  LiveView with a list, a details page, and create, update and destroy
  forms for one resource. It reads the resource, its actions and its
  policies, so most pages need only a field list.

Before you write a page by hand in an app that uses AshQuick, look in the
router for `quick_view/3`. Most CRUD pages there are QuickViews. Write a
plain LiveView only for a page that is not CRUD over one resource, such as
a dashboard or a scanner.

## Where the details are

Read these instead of searching `lib/`. Paths are inside `deps/ash_quick/`.

| Question | Read |
|---|---|
| Install, config, assets, live session | `guides/installation.md` |
| What a resource must have, the generators | `guides/resources.md` |
| The lock and the audit trail | `guides/versioning-and-audit.md` |
| Page size, sorting, filtering | `guides/lists.md` |
| Inputs, errors, full-page forms, downloads | `guides/forms.md` |
| Policies, surfaces, the route gate | `guides/authorization.md` |
| Translations, labels, timezones, RTL | `guides/localization.md` |
| S3, local disk, private bucket | `guides/storage.md` |
| Error reporting, telemetry, CI check | `guides/production.md` |
| Asserting on pages, testing prints | `guides/testing.md` |
| Every `ash_quick do` section | moduledoc of `AshQuick`, `lib/ash_quick.ex` |
| Every QuickView option | `lib/ash_quick/liveview/quick_view.ex` |
| Sidebar, apps grid, nav entries, icons, groups | `lib/ash_quick/nav.ex` |
| The scope: actor, tenant, real actor, IP, timezone, locale | `lib/ash_quick/scope.ex` |
| Which routes a scope may open | `lib/ash_quick/access_control.ex` |
| Storage callbacks for your own backend | `lib/ash_quick/storage.ex` |
| Every `config :ash_quick` key | `lib/ash_quick/config.ex` |
| `adjust_form/2` and its functions | `lib/ash_quick/form_state.ex` |
| Previous/next on a details page | `lib/ash_quick/liveview/neighbours.ex` |
| Every check of `mix ash_quick.check` | `lib/ash_quick/check.ex` |

The moduledocs are the reference. Each guide explains a topic and links to
them.

## How a request reaches a page

```elixir
# router.ex, inside a live_session whose on_mount runs
# AshQuick.LiveView.Mount first and AshQuick.LiveView.RouteGate last
import AshQuick.LiveView.Router

quick_view "/products", MyAppWeb.ProductLive.Quick
```

`quick_view/3` writes four routes, and `:only` / `:except` pick among them
by these names. They are route shapes, never resource action names:

| Shape | Path | Shows |
|---|---|---|
| `:index` | `/products` | the list |
| `:create` | `/products/create` | the create form, in a modal over the list |
| `:show` | `/products/:id` | the details page |
| `:action` | `/products/:id/:action` | any update or destroy of the record, in a modal over its page |

- An action that takes input opens a form. One that takes none opens a
  confirmation. There is no browser dialog.
- `?action=` names a second list or create on the URLs without an id:
  `/products?action=newest_first`. Under an id, the action comes from the
  path only.
- The path lives only in the router. The view reads it as `@base_path`. A
  QuickView routed with a plain `live/3` raises.
- QuickView sets no layout. The `live_session` sets it.

The shell around the pages belongs to the host app, and
`mix igniter.install ash_quick` writes all of it: the scope
(`AshQuick.Scope`), the live session, the layout, the nav
(`AshQuick.Nav`), the access control (`AshQuick.AccessControl`), the audit
store, `AshQuick` in the supervision tree, and the `app.js` and `app.css`
lines. `guides/installation.md` explains each one.

## Use the generators

```console
$ mix igniter.install ash_quick                                # once per app
$ mix ash_quick.gen.resource MyApp.Catalog.Product             # add the extension, queue the migration
$ mix ash_quick.gen.quick_view MyApp.Catalog.Product --grant-to admin  # view, route and grant
```

`gen.quick_view` writes the view, adds the route next to the other
QuickViews, and grants the path to the roles you name. Without
`--grant-to`, no role may open the page, and the route gate answers 403.
The sidebar finds a routed QuickView by itself. The apps grid shows a page
only through a `group` in the nav.

Run `mix ash_quick.check` after you add a resource, a route or a nav entry.
It finds what a compile cannot see: two resources on one liveness prefix, a
QuickView routed with `live/3` or without the route gate, a control that
leads to a route `:only` left out, and a nav, router and access control
that disagree. `--strict` exits 1 on a defect, for CI.

## The resource

### What the extension adds

`extensions: [AshQuick]` adds columns, so it needs a migration. Generate
it and read it before you run it.

| Added | When |
|---|---|
| `version` | unless versioning is turned off |
| `inserted_at`, `updated_at` | unless declared `false` in `bookkeeping` |
| `inserted_by_id`, `updated_by_id` | unless declared `false`; they point at `:actor_resource` |
| `active` | only when `activation` is declared |

Each is added only if the resource does not define it already.

### What a resource must have

Each of these is checked when the code compiles. The error names the
resource and what to write.

- **An `:id` that addresses one row.** Make it the primary key, or declare
  `identity :unique_id, [:id]`. A composite-keyed join resource should not
  carry the extension.
- **A display label.** It names a record in pickers, headers and print
  file names. It is `:display_name` or `:name` when the resource has one.
  Otherwise declare it, and use a calculation for a label made of several
  fields:

  ```elixir
  ash_quick do
    display do
      label :code
    end
  end
  ```

- **A lookup action**, on every resource that a list reads or a picker
  searches. It defaults to `:index` with a `:search` argument. It must
  accept `nil` for the argument and declare `pagination` with a
  `default_limit`:

  ```elixir
  read :index do
    argument :search, :string
    pagination offset?: true, default_limit: 20, required?: false
    filter expr(is_nil(^arg(:search)) or contains(name, ^arg(:search)))
  end
  ```

- **The extension on every resource a page names**, such as the
  destination of a relationship it shows or picks from.

### The `ash_quick` block

Write only what differs from the default. A resource that declares nothing
still gets liveness, versioning, bookkeeping and audit.

| Section | Default | Declare it to |
|---|---|---|
| `liveness` | on; topic prefix is the `short_name` | stop publishing, rename the prefix, or list `quiet` updates |
| `display` | `label` from `:display_name` or `:name` | set the label, a `hint` that tells two records apart, or the `path` a record opens at |
| `labels` | humanized names | reword a field, action or value, and add form `help` text |
| `forms` | every form opens in a modal | open big forms as a page: `full_page [:register]` |
| `lookup` | `action :index`, `search_argument :search` | search through another read action |
| `activation` | off | add `:active`, `:activate` and `:deactivate`, and hide inactive records from pickers |
| `versioning` | on, `attribute :version` | turn the lock off |
| `bookkeeping` | all four fields on | declare a field `false`, or rename it |
| `audit` | on, store from `:audit_resource` | use another store, `exclude_actions`, `read_actions`, `record_context`, or turn it off |
| `read_only_fields` | none | let only some actors write a field |

`AshQuick.Info` reads each declaration back.

### Versioning: what every caller must do

Every update and destroy checks the `version` the caller loaded, then adds
one. So:

- **Handle `Ash.Error.Changes.StaleRecord`.** It means someone else changed
  the record first. Show it as "reload". Do not rescue it away, and do not
  turn versioning off to avoid it.
- **Keep each action's `require_atomic?`.** The lock works for atomic and
  non-atomic updates.
- **A bulk write by query, or by `:atomic_batches`, needs `:stream`** in
  its strategies when it changes something: `strategy: [:atomic, :stream]`.
- `Ash.update_many/4` locks each loaded record in one `MERGE`. That needs
  PostgreSQL 17, declared in the repo's `min_pg_version`.
- An update that changes nothing, or only bookkeeping fields, is not
  checked and does not bump `version` or stamp `updated_by`.
- Not checked: an upsert, and a hand-built record with version `1`.

Turn it off only where no write can be lost, such as an append-only log.

### Audit: what the store needs

Every create, update and destroy writes a row to the audit store, inside
the same transaction.

- Keep the store free of validations. A refused row fails the write with
  `AshQuick.Audit.WriteError`.
- Allow `nil` in `actor_id` and `real_actor_id`. A write with no actor is
  recorded too. On a resource that stamps `inserted_by` and `updated_by`,
  a create or update with no actor is refused, so only its destroys are
  recorded without one.
- Background jobs should say what they are:
  `context: %{action_source: "nightly_sync"}`. Other context keys are kept
  only when the resource lists them in `record_context`.
- AshQuick writes the store with `authorize?: false`. The generated store
  forbids all other reads until you edit its `:read` policy.

## The QuickView

```elixir
defmodule MyAppWeb.OrderLive.Quick do
  use AshQuick.LiveView.QuickView,
    resource: MyApp.Sales.Order,
    sort_by: [placed_at: :desc],
    list: [
      fields: [:number, :placed_at, [customer: :name], :total],
      sortable: [:number, :placed_at],
      filterable: [:defaults, customer: :name],
      new_action_label: "New order"
    ],
    details: [
      fields: [:number, {:total, label: "Total (net)"}, :customer],
      load: [lines: [:product]],
      featured_actions: [:update, :confirm]
    ],
    form: [widgets: %{notes: &__MODULE__.notes_input/1}]
end
```

The options, in short. The QuickView moduledoc has the full rules.

- Top level: `:resource` (required), `:sort_by`, `:load`, `:base_filter`,
  `:sidebar`, `:filters`, `:export_fields`, `:liveness_options`.
- `:list`: `:fields`, `:load`, `:default_action` (defaults to the lookup
  action), `:new_action_label`, `:bulk_actions`, `:sortable`,
  `:filterable`.
- `:details`: `:fields`, `:load`, `:default_action` (defaults to `:read`,
  or to the primary read when there is no `:read`; update and destroy forms
  read their record through it too),
  `:featured_actions` (defaults to `[:update, :destroy]`; the rest go in a
  "More actions" menu).
- `:form`: `:widgets`.

A field is an atom (`:name`), a path through relationships
(`[customer: :name]`), or either one with options:
`{:name, label: "Full name"}`, `{:state, widget: &__MODULE__.state_badge/1}`.
A relationship on its own shows the related record's label.

Things that are easy to get wrong:

- **Forms come from the action.** One input for each accepted attribute and
  argument. To change the fields, change the action. A widget only changes
  how a field is drawn.
- **`:filters` is a list of string-keyed maps**, each one a checkbox in
  the list's Filter menu. QuickView does not import `Ash.Expr`, so put
  `require Ash.Expr` above the `use` line and write `Ash.Expr.expr/1`:

  ```elixir
  filters: [
    %{"name" => "open", "label" => "Open", "expression" => Ash.Expr.expr(state == :open)}
  ]
  ```

- **`sortable` and `filterable` default to every field Ash can sort or
  filter in the database.** On a large table, name the indexed fields.
  `[]` turns the feature off. `filterable:` can also name one belongs_to
  hop (`customer: :name`), or a relationship alone (`:brand`, `:tags`,
  `[tags: :group]`), which filters by the related records: Any Of and None
  Of their primary keys, plus `=` and `!=` one key where every step is a
  belongs_to.
- **The filter form can be drawn on a page of your own**, to keep a filter
  or pick a report's rows: the live component
  `AshQuick.LiveView.Components.FilterForm`, given `resource`, `scope` and
  an `on_apply` function. It hands back the filter as the text a list reads
  from its link's `custom_filter` parameter. Keep that text as it is.
- **`AshQuick.FilterText` uses that kept text**: `query/4` filters an
  `Ash.Query` by it for one reader. It answers `{:dropped, query}` when
  rows were left out: ones the reader may not filter by, and ones with no
  value yet. Only `{:ok, query}` holds every row. `list_path/2` links to a
  list, `all/1` and `narrow/4` join filters and add a row, and `summary/1`
  draws what the filter does, with a note when rows are left out.
- **Readers save filters only when a store is configured**:
  `config :ash_quick, saved_filter_resource: MyApp.SavedFilters.SavedFilter`.
  `mix ash_quick.gen.saved_filters` generates the store, an Ash resource
  whose policies decide who sees and changes a saved filter. A saved filter
  belongs to a resource, sits in the Filter menu beside `:filters`, and is
  applied whole or not at all. `AshQuick.SavedFilter.Store` lists what the
  store must have and shows how to split saved filters by page or share
  them.
- **`bulk_actions` left out** offers every public update and destroy that
  takes no input. Given, it is exactly that list. An action that takes an
  upload, an embed or managed related records does not compile there.
- **A `sensitive?` field's value is never shown, and it is never sorted or
  filtered.** Naming one in
  `sortable:`, `filterable:` or `sort_by:` does not compile. One inside an
  embed is masked too. On an update form a blank one keeps the stored
  value.
- **A list of plain values with no fixed set**, such as `{:array, :string}`
  in an action's inputs, does not compile, because one text input cannot
  post a list. Give it `one_of`, an enum, a widget or a `form_inputs`
  entry.
- **A form that edits stored related records through `manage_relationship`
  needs their whole primary key public**, or the page does not compile. A
  row that cannot post its key would be matched by its place, and a single
  record would be replaced by a new one. Make every key field public: drop
  `public?: false` from `uuid_primary_key`, or add `public?: true` to a
  plain key attribute.
- **Unknown query params are dropped from the URL.** Keep your own page
  state in assigns.

## Customizing, smallest change first

Reach for the first step that does the job.

1. **Labels and help text in the resource.** They apply on every page,
   form, filter and export:

   ```elixir
   ash_quick do
     labels do
       label :vat_number, "VAT number"
       label :status, :paid_off, "Paid off in full"
       help :price, "Before tax"
     end
   end
   ```

2. **A field's `label:` or `widget:` in the QuickView.** A list or details
   widget is a function component that gets `@value`, `@record` and
   `@scope`.

3. **A form widget for one field:** `form: [widgets: %{field => fun}]`. It
   gets `@field`, `@phx_field` (the `Phoenix.HTML.FormField`), `@form`,
   `@help`, `@scope` and `@resource`, and draws its own input and errors.
   For a `belongs_to`, the key is the relationship (`:brand`), not
   `:brand_id`.
   A `:map` field drawn as several inputs arrives with `_unused_<key>` and
   `_used_<key>` beside its keys while the form validates. A change that
   checks the map's keys must skip them, and must not assume every key is a
   string: code that calls the action can pass atom keys.

4. **An input for every field of a type**, in every form:
   `config :ash_quick, form_inputs: %{MyApp.Types.Phone => MyAppWeb.PhoneInput}`
   in `config.exs`. The module implements `AshQuick.FormInput`.

5. **A form that changes with its values:** define `adjust_form/2` in the
   QuickView. It takes an `AshQuick.FormState` and returns it narrowed:

   ```elixir
   alias AshQuick.FormState

   defp adjust_form(%{action: %{name: action}} = state, _options)
        when action in [:create, :update] do
     discount? = FormState.value(state, :kind) == :discount

     state
     |> FormState.hide(:discount_reason, not discount?)
     |> FormState.mark_required(:discount_reason, discount?)
   end

   defp adjust_form(state, _options), do: state
   ```

   - Guard on the action. It runs for every form, a destroy's too, and a
     field the action does not take raises.
   - It runs on every event, so state the whole rule each time.
   - It only changes what is drawn. The API and hand-made posts never run
     it. Put every rule a save must keep in the resource, such as
     `validate present(:discount_reason), where: [...]`.
   - It runs on a bulk action's form too. There `state.bulk?` is `true`
     and `state.record` is an empty record: it holds no row's values.
     Branch on `bulk?`, and hide a field there, do not disable it.
   - Also: `disable/3`, `put_label/3`, `put_help/3`, `filter/3` (narrow a
     picker), `options/3` (narrow a fixed set) and `update_each/3` (every
     sub-form row).

6. **A value filled in when the form opens:** a change on the action that
   checks `AshQuick.form_stage/1`. It sees `AshQuick.form_build_stage/0`
   only when a QuickView form opens, so other callers are left alone:

   ```elixir
   def change(changeset, _opts, _context) do
     if AshQuick.form_stage(changeset) == AshQuick.form_build_stage() do
       Ash.Changeset.set_argument(changeset, :note, suggested_note(changeset))
     else
       changeset
     end
   end
   ```

   A change cannot give sub-form rows. For rows, or for values from the
   socket's assigns (such as the id of a record to copy), define
   `prefill_form/2` in the QuickView. It returns params for a create form,
   runs once as the form opens, and wins over a build-stage change:

   ```elixir
   defp prefill_form(%{assigns: %{copy_from: id}} = socket, _options)
        when is_binary(id) do
     order = MyApp.Sales.get_order!(id, load: [:lines], scope: socket.assigns.scope)
     lines = Enum.map(order.lines, &%{product_id: &1.product_id})
     %{customer_id: order.customer_id, lines: lines}
   end

   defp prefill_form(_socket, _options), do: %{}
   ```

   Set the assign in your own event before the patch to the create, and
   clear it in `after_handle_params/2`, which runs after the form is built.

7. **A custom template for one action:** `action_<name>.html.heex` next to
   the QuickView module, such as `action_read.html.heex` for the details
   page or `action_approve.html.heex` for a form. It gets every socket
   assign (`@record`, `@resource`, `@params`, `@scope`, `@options`) and,
   for a form, `@form`, `@uploads`, `@ash_quick_background` and
   `@ash_quick_form_state`.
   - A QuickView imports no components. Call one with its module name
     (`<AshQuick.Components.icon name="hero-check" />`), or add
     `import AshQuick.Components, only: [icon: 1]` to the QuickView module
     to write `<.icon>`. Your own components work the same way.
   - A form template draws the built-in inputs with `form_fields/1`, and
     Cancel with `cancel_button/1`:

     ```heex
     <AshQuick.Components.form_fields
       form={@form}
       state={@ash_quick_form_state}
       scope={@scope}
       uploads={@uploads}
       only={[:customer, :lines]}
     />
     <AshQuick.Components.cancel_button background={@ash_quick_background} />
     ```

     `only` or `except` take field names, and `title` heads the group. Use
     it several times in one `simple_form` to put content between groups:
     the save takes them all. It draws pickers, sub-forms with Add and
     remove, help, errors and `form: [widgets: ...]`.
   - Draw a timestamp input with `AshQuick.Components.zoned_datetime_input/1`,
     not a bare `datetime-local`, which reads as UTC.
   - A template with its own `<.form>` gives it an `id` and
     `phx-hook="AshQuick.Components.SubmitLock"`, so it locks while it
     saves. `AshQuick.Components.simple_form/1` with an `id` does this
     already.
   - Draw a resource's names with `AshQuick.Labels`, so they match the
     other pages.
   - A custom details page builds on the default page's parts in
     `AshQuick.Components`, not on hidden modules: `details_header/1`
     (back link, title, who wrote it, action buttons, arrows),
     `action_button/1` (drawn only when the actor may run the action),
     `field_value/1` (one value as the details page draws it),
     `details_fields/1` (the rows, from `@fields`) and `not_found/1` (for
     `@record == nil`). See "A custom details page" in
     `AshQuick.LiveView.QuickView`.
   - A custom details page places the previous/next arrows and the
     "21 of 45" counter with
     `<AshQuick.Components.neighbour_nav neighbours={@neighbours} />`. It
     draws nothing on a details page opened with no list before it.

8. **Lifecycle hooks and events.** Define `after_mount/2` or
   `after_handle_params/2` (both private, `(socket, options)`, returning the
   socket) to add assigns or redirect. Define `handle_event/3` for your own
   events. The event names QuickView uses are listed in its moduledoc. Avoid
   them.
   - An event that runs an action flashes its error with
     `AshQuick.error_message(error, resource)`: field labels, translated
     messages, a policy's `error_message`, and nothing internal.
   - To open the next record from your own event on a details page, do
     not query for it. The page keeps the list's page of rows:

     ```elixir
     alias AshQuick.LiveView.Neighbours

     def handle_event("done", _params, socket) do
       # ... your own write ...
       needs_work? = &(&1.status == :pending)

       path =
         Neighbours.neighbour_path(socket, :next, where: needs_work?) ||
           Neighbours.first_path(socket, where: needs_work?)

       {:noreply, push_patch(socket, to: path || socket.assigns.base_path)}
     end
     ```

     `neighbour_path/3` reads nothing and works after the write has moved
     the record out of the list's filter. `first_path/2` reads the list's
     current page again, for when the kept rows have run out. Both return
     `nil` when there is no row. On a details page opened with no list
     before it, `neighbour_path/3` is `nil` and `first_path/2` reads the
     default list.

## Policies and controls

AshQuick shows a control only when the actor may run the action. It asks
with `AshQuick.can?/4`, which sets `action_source` in the context to the
surface asking: `:ash_quick_details`, `:ash_quick_list` or
`:ash_quick_list_bulk`.

The run is different. Every create, update and destroy a QuickView runs
carries `AshQuick.form_source/0` (`:ash_quick_form`), whether it came from
the button, a typed URL or a hand-sent event. So:

- **A surface policy hides a button. It never refuses the run.** A rule
  that depends on the record's state needs both a surface policy and a
  validation:

  ```elixir
  policy action(:approve) do
    forbid_if context_equals(:action_source, :ash_quick_list)
    authorize_if MyApp.Checks.ActorIsReviewer
  end
  ```

- **An action QuickView must never run** also forbids
  `context_equals(:action_source, :ash_quick_form)`.
- **In a custom template, call `AshQuick.can?/4`, not `Ash.can?/2`**, and
  pass the record when there is one:
  `AshQuick.can?({@record, :approve}, @scope, :ash_quick_details)`.
- **A check builds the changeset**, so the action's changes and validations
  run on every page that shows the button, sometimes with no record
  (`changeset.data.id` is `nil`). Move a validation that queries to
  `before_action?: true`, or return `:ok` when `AshQuick.probe?/1` is true.
- **Field policies decide what a page shows.** They do not stop writes. To
  refuse a write to a field, use an action policy with
  `changing_attributes/1`. For a field everyone reads but only some may
  write, use `read_only_fields` with an `AshQuick.ReadOnlyFields.Check`.
- **Which pages a scope may open** is the access control's answer, not
  `Ash.can?`, because a filter policy allows a read that returns nothing.
  `AshQuick.LiveView.RouteGate` enforces it and answers 403 for a route the
  scope is not granted.

## Live updates

A page is live when its resource publishes, which is the default. The view
declares nothing.

- The message is an `AshQuick.PubSub.Notice` that names the record and the
  kind of write. The page reads again as its own reader.
- A page also listens to the related records it loaded. A value computed in
  SQL (an aggregate or an expression calculation) loads no records, so
  give `liveness_options: [extra_records: fun]` the records to listen to.
- A live list never moves a row while it is open. A changed row is read
  again in its place, a row that left shows "No longer available", and a
  new match shows a bar with a Reload button.
- Two resources must not share a liveness `prefix`. `mix ash_quick.check`
  finds it.
- A QuickView does not compile when it sets `liveness_options` over a
  resource that publishes nothing, or when its resource publishes and no
  `:endpoint` is configured.

## Printing and downloads

- **Print:** `change {AshQuick.Print, template: MyApp.LetterTemplate}` on a
  create or update. The template implements `AshQuick.PrintTemplate`. The
  PDF is rendered after the action commits and sent to the tab, which
  saves it (`delivery: :download`, the default) or opens the print dialog
  (`delivery: :print`). It needs
  `chromic_pdf`, or your own `:pdf_renderer`. Escape every record value the
  template writes into its HTML, because Chrome renders it on the server.
- **Any file an action makes:** mark the record the action returns. The
  file goes over the socket, so keep it small:

  ```elixir
  Ash.Resource.put_metadata(record, :ash_quick_download, %{
    data: bytes,
    filename: "contract.pdf",
    content_type: "application/pdf"
  })
  ```

## Testing

- Target the action modal: `form("#ash-quick-action-modal form")`. The
  page under it is in the DOM too, so a bare `"form"` matches both.
- Read a details value by its `data-field`, which is the field's path:

  ```elixir
  assert_has(session, ~s([data-field="customer.name"] dd), text: name, exact: true)
  ```

  Always quote the name. A custom template sets the same attribute with
  `AshQuick.LiveView.QuickField.data_field/1`.
- A number input is `type="text"`. A `Money` field posts
  `%{"amount" => "10", "currency" => "USD"}`.
- With no Chrome in tests, set `config :ash_quick, pdf_renderer:` to a
  module that returns the template's HTML. See `AshQuick.PdfRenderer`.

## Common mistakes

- Routing a QuickView with `live/3` instead of `quick_view/3`.
- Reading `:only` / `:except` as resource action names.
- Adding the extension without a migration for its columns.
- Setting `:endpoint`, `:actor_resource`, `:audit_resource` or
  `:form_inputs` in `runtime.exs`. Resources and QuickViews read them while
  they compile, so they belong in `config.exs`.
- Putting a key of your own under `config :ash_quick`. `AshQuick` checks
  the configuration when it starts (`AshQuick.Config.validate!/0`). A key
  it does not know, or a value it cannot use, stops the app from booting.
- Swallowing `StaleRecord`, or turning versioning off to get an atomic bulk
  write.
- Hiding a button with a policy and leaving the action open to a typed URL.
- A bare `Ash.can?/2` in a custom template.
- Selecting `"form"` in a LiveView test of an action.
- Expecting `adjust_form/2` to enforce a rule. It only draws.
- Generating a QuickView without `--grant-to`, then wondering why it
  answers 403.
- Putting a QuickView's page in no nav `group`, so the apps grid has no
  tile for it.
