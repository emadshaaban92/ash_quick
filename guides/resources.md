# Resources

## The extension

```elixir
use Ash.Resource,
  domain: MyApp.Catalog,
  extensions: [AshQuick]
```

That one line turns AshQuick on for the resource. It **adds columns**, so you
need a migration:

| Added | When |
|---|---|
| `version` (integer, default `1`) | always, unless versioning is turned off |
| `active` (boolean, default `true`) | only when `activation` is declared |
| `inserted_at`, `updated_at` (`utc_datetime_usec`, `always_select?`) | unless declared `false` |
| `inserted_by_id`, `updated_by_id` (foreign keys to `:actor_resource`, not writable) | unless declared `false` |

Each one is added only if the resource does not define it already. If the
resource defines the attribute or the relationship itself, its own
definition is kept. A `bookkeeping` declaration that does not match the
fields the resource has does not compile. Generate the migration and read it
before you run it.

The extension also:

- adds the audit change to every create, update and destroy;
- puts the optimistic lock on every update and destroy;
- sets up the resource's PubSub publications, so an open page sees every
  write to its record.

The [Versioning and audit guide](versioning-and-audit.md) explains what the
lock and the audit mean for code that calls the resource.

The `AshQuick` moduledoc documents each section of the `ash_quick` block:
`liveness`, `display`, `labels`, `forms`, `lookup`, `activation`,
`versioning`, `bookkeeping`, `audit` and `read_only_fields`. It also covers
the `:impersonate` action that the actor resource gets.

When an AshQuick verifier refuses a declaration, `mix compile` fails with
the verifier's message. This is an error, not a warning, so it does not
depend on `--warnings-as-errors`. Verifiers from other extensions, and from
Ash itself, still report as warnings through Spark.

## What a resource must have

There are three requirements. Each is checked when the resource compiles.

### An `:id` that identifies one row

Pages use `record.id` in three places: a list row's DOM id, the event that
says which row was clicked, and the details URL `/<path>/:id`. The audit row
also records it. So `:id` must be the primary key, or have an identity of
its own: `identity :unique_id, [:id]`.

A join resource with a composite key meets neither rule. Leave the extension
off it until a page needs it.

### A display label

The label is the field that names a record in a dropdown option, a details
header or a print filename. A resource with a `:display_name` or `:name`
field needs no declaration. A resource with neither does not compile until
you declare one:

```elixir
ash_quick do
  display do
    label :code
    hint :email
    path "/users"
  end
end
```

- `label` should be short, because a dropdown option shows it.
- `hint` tells apart two records with the same label. It is shown under each
  option and each picked tag, and as a link's tooltip. Use an attribute or a
  cheap calculation for it, not an aggregate.
- `path` is the QuickView a record opens at, when the resource has more than
  one.

See "Display" in the `AshQuick` moduledoc.

### A lookup action

This is needed only when something searches the resource. The list page, its
export and every relationship picker that points at the resource read
through the lookup action:

```elixir
ash_quick do
  lookup do
    action :index
    search_argument :search
  end
end
```

Both values above are the defaults. The action must exist, accept the search
argument (including `nil`) and declare `pagination`.

A resource with no lookup action still compiles on its own. A QuickView that
lists it, or a form with a picker that points at it, does not compile, and
the error names the resource.

See "Lookup" in the `AshQuick` moduledoc. The [Lists guide](lists.md) says
what the action's pagination decides.

## Generators

```console
$ mix ash_quick.gen.resource MyApp.Catalog.Product
```

This adds `extensions: [AshQuick]` to an existing resource and queues the
migration. It tells you which columns will be added, and whether the
resource has no field to name a record by. See
`Mix.Tasks.AshQuick.Gen.Resource`.

```console
$ mix ash_quick.gen.quick_view MyApp.Catalog.Product --grant-to admin
```

This writes the QuickView with a starter field list, adds one `quick_view/3`
line to the router next to the other QuickViews, and grants the path to each
role you name with `--grant-to` in your `AshQuick.AccessControl`. Without
`--grant-to`, the installed access control grants the page to nobody, and
the task tells you so. See `Mix.Tasks.AshQuick.Gen.QuickView`.

The sidebar finds the page from its route. The apps grid does not: a tile
there is a `group` in your nav (`AshQuick.Nav`), and where the page belongs
is your choice.

## The page

`AshQuick.LiveView.QuickView` documents every option a page takes: the list
and details fields, the form's widgets, predefined filters, export fields,
lifecycle hooks, custom action templates and the sidebar. The other guides
cover what the pages do.
