# Resources

## The extension

```elixir
use Ash.Resource,
  domain: MyApp.Catalog,
  extensions: [AshQuick]
```

That one line is the whole opt-in, and it **adds columns**, so it means a
migration:

| Added | When |
|---|---|
| `version` (integer, default `1`) | always, unless versioning is disabled |
| `active` (boolean, default `true`) | only when `activation` is declared |
| `inserted_at`, `updated_at` (`utc_datetime_usec`, `always_select?`) | unless declared `false` |
| `inserted_by_id`, `updated_by_id` (FKs to `:actor_resource`, not writable) | unless declared `false` |

Every one of them is add-if-absent: a resource that already defines the
attribute or the relationship keeps exactly what it wrote, and a
`bookkeeping` declaration that disagrees with the fields in either direction
does not compile. Generate the migration and read it before
running it.

The extension also attaches the audit change to every create, update and
destroy, puts the optimistic lock on every update and destroy, and wires the
resource's PubSub publications, so a page open on a record hears every write
to it. The [Versioning and audit guide](versioning-and-audit.md) says what the
lock and the audit change for the code that calls the resource. The `AshQuick`
moduledoc documents each section of the `ash_quick` block: `liveness`,
`display`, `labels`, `forms`, `lookup`, `activation`, `versioning`,
`bookkeeping`, `audit` and `read_only_fields`, and the `:impersonate`
action the actor resource gains.

A declaration any AshQuick verifier refuses fails `mix compile` with the
verifier's message, whatever flags the host compiles with. It is an error, not
a warning that `--warnings-as-errors` alone would turn into one. Other
extensions' verifiers, Ash's own among them, report through Spark as warnings.

## What a resource must have

Three things, each checked while the resource compiles.

**An `:id` attribute that addresses exactly one row.** Pages build a list
row's DOM ids from `record.id`, push it back over the socket to say which row
was clicked, and serve details at `/<path>/:id`; the audit row records it as
the record's identifier. Either make it the primary key or declare
`identity :unique_id, [:id]` over the key the resource already has. A
composite-keyed join resource satisfies neither and should not carry the
extension until a page needs it.

**A display label**: the field a record is named by in a dropdown option, a
details header or a print filename. A resource defining `:display_name` or
`:name` needs no declaration. One named by neither does not compile:

```elixir
ash_quick do
  display do
    label :code
    hint :email     # tells two records with one label apart
    path "/users"   # the QuickView a record opens at, when there are several
  end
end
```

Keep the label short, since it is what a dropdown option shows. The `hint` is
shown under each option and each picked tag, and as a link's tooltip, so
prefer an attribute or a cheap calculation over an aggregate. See "Display" in
the `AshQuick` moduledoc.

**A lookup action**, if anything searches the resource. The list page, its
export and every relationship picker pointing *at* the resource read through
it:

```elixir
ash_quick do
  lookup do
    action :index           # the default
    search_argument :search # the default
  end
end
```

The action has to exist, accept the search argument (including `nil`) and
declare `pagination`. Nothing is generated for a resource that declares none,
but a QuickView listing it, or a form whose picker points at it, refuses to
compile without one, and the error names the resource. See "Lookup" in the
`AshQuick` moduledoc, and the [Lists guide](lists.md) for what its pagination
decides.

## Generators

```console
$ mix ash_quick.gen.resource MyApp.Catalog.Product
```

Adds `extensions: [AshQuick]` to a resource that already exists, and names the
columns that costs before you run the migration it queues. It also says when
the resource has no field to name a record by. See
`Mix.Tasks.AshQuick.Gen.Resource`.

```console
$ mix ash_quick.gen.quick_view MyApp.Catalog.Product --grant-to admin
```

Writes the QuickView with a starter field list, routes it with one
`quick_view/3` line beside the QuickViews already routed, and grants the path
to each role `--grant-to` names in the application's
`AshQuick.AccessControl`. Without `--grant-to`, the installed access control
grants the page to nobody, and the task says so. See
`Mix.Tasks.AshQuick.Gen.QuickView`.

A tile in the apps grid is a `group` in the nav (`AshQuick.Nav`), a decision
about where the page belongs, which is left to you.

## The page

`AshQuick.LiveView.QuickView` documents every option a page takes: the list
and details fields, the form's widgets, predefined filters, export fields,
lifecycle hooks, custom action templates and the sidebar. The rest of these
guides cover what those pages do.
