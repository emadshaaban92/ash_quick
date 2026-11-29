# AshQuick usage rules

AshQuick has two parts that work together:

- a Spark extension (`extensions: [AshQuick]`) that gives an Ash resource
  an identity, an optimistic lock, bookkeeping fields and an audit trail;
- a LiveView generator (`use AshQuick.LiveView.QuickView`) that renders
  list, details, create and update pages from the resource.

**The full rules are in the `ash-quick` agent skill that comes with this
package**, at `deps/ash_quick/usage-rules/skills/ash-quick/SKILL.md`. To
enable it, list the package in your `mix.exs`:

```elixir
usage_rules: [
  skills: [
    location: ".claude/skills",
    package_skills: [:ash_quick]
  ]
]
```

Then `mix usage_rules.sync` writes it to
`.claude/skills/ash-quick/SKILL.md`. It covers routing, navigation, view
options, field and widget formats, loading, lifecycle hooks, the action
modal, custom action templates, which controls are shown, bulk actions,
printing, filters, real-time updates, every `ash_quick do` section with its
default, what a resource must have, configuration, the modules your app
provides, and common mistakes.

That file is the only copy of the rules. This file does not repeat them, so
the two cannot disagree. If you do not use skills, read it directly.

## The three most important things

Know these before you write a resource.

**`extensions: [AshQuick]` adds columns, so it needs a migration.** The
columns are `version`, `inserted_at`, `updated_at`, `inserted_by_id` and
`updated_by_id`, plus `active` (NOT NULL) if activation is declared. Each is
added only if the resource does not define it already.

**Versioning is on by default.** Every `:update` and `:destroy` checks the
`version` the caller loaded and adds one to it. Every caller must handle
`Ash.Error.Changes.StaleRecord`.

- The lock works for atomic updates too, so each action keeps its own
  `require_atomic?`.
- `Ash.update_many/4` locks each loaded record in one `MERGE`. This needs
  PostgreSQL 17 or later, which AshQuick requires. Declare it in the repo's
  `min_pg_version`.
- A bulk write by query or by `:atomic_batches` that changes anything needs
  `:stream` in its strategies. The lock cannot see the rows' versions
  there, so it refuses the atomic strategy.
- Turn versioning off only where nothing can be lost: an append-only log,
  or a row that only one writer touches.

**Three things are required to compile.**

- An `:id` that identifies exactly one row. The views build DOM ids from it
  and route on it.
- A display label. It is taken from `:display_name` or `:name`, and must be
  declared otherwise.
- A lookup action, wherever something searches the resource. It must accept
  the search argument and declare `pagination`.

## Use the generators

There are three tasks. Each one writes everything its target needs to work,
not only the one file it is named after.

```console
$ mix igniter.install ash_quick                      # config, audit store, nav, access control, router
$ mix ash_quick.gen.resource MyApp.Catalog.Product   # the extension, and the columns it adds
$ mix ash_quick.gen.quick_view MyApp.Catalog.Product # the view, its route, and its grant
```

Use them before you write a QuickView by hand. The generator avoids two
common mistakes:

- A route with no grant in the `AshQuick.AccessControl`. The
  `AshQuick.LiveView.RouteGate` answers 403 for it and does not say why.
- A QuickView routed with a plain `live/3`. It has no base path at request
  time.

## Run the check

`mix ash_quick.check` reports problems that a resource verifier cannot see:

- two resources that share a liveness prefix;
- a QuickView routed with a plain `live/3`;
- a control that leads to a route that `:only` or `:except` left out;
- every way a nav, a router and an access control can disagree about a
  path.

It also reports a resource with no extension at all, as an advisory.

Run it after you add a resource, a route or a nav entry. `--strict` fails
on defects and never on advisories. If you mean to keep something it
reports, record that with `config :ash_quick, check: [exempt: [...]]`.

## Reference

The moduledocs are the place to check an exact signature or option:

- `AshQuick`: every `ash_quick do` section, `AshQuick.can?/4`, and the
  context a form sets (`form_source/0`, `form_stage/1`)
- `AshQuick.LiveView.QuickView`: every view option
- `AshQuick.LiveView.Router`: `quick_view/3` and the four route shapes
- `AshQuick.Config`: every `config :ash_quick` key
- `AshQuick.Check`: every check `mix ash_quick.check` runs
- `Mix.Tasks.AshQuick.Install`: what the installer writes, and what it
  leaves to you
- `guides/installation.md`: installing and setting up AshQuick in an app.
  The other guides are next to it in `guides/`.
