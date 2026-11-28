# AshQuick

Declarative CRUD LiveViews for [Ash](https://hexdocs.pm/ash) resources.

A resource gains `extensions: [AshQuick]`, a module declares
`use AshQuick.LiveView.QuickView`, and the router mounts it with
`quick_view/3`. That gives the resource a list, a details page, and create
and update forms, with filtering, sorting, pagination, relationship pickers,
Excel and CSV export, printing, optimistic locking, an audit trail and live
updates.

## Installation

```elixir
def deps do
  [{:ash_quick, github: "emadshaaban92/ash_quick"}]
end
```

```console
$ mix igniter.install ash_quick
```

The installer writes the configuration, the audit store and its migration, a
starter nav and access control, the scope and the live session the pages are
served in, and the asset wiring. AshQuick needs PostgreSQL 17 or later on
AshPostgres, and its components are written in
[daisyUI](https://daisyui.com) 5 classes. The
[Installation guide](guides/installation.md) covers what the installer writes
and how to wire it by hand.

## A first page

```elixir
defmodule MyApp.Catalog.Product do
  use Ash.Resource,
    domain: MyApp.Catalog,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshQuick]

  # attributes :id, :name, :price, ...

  actions do
    defaults [:read, :destroy, create: :*, update: :*]

    read :index do
      argument :search, :string
      pagination offset?: true, default_limit: 20, required?: false
      filter expr(is_nil(^arg(:search)) or contains(name, ^arg(:search)))
    end
  end
end
```

```elixir
defmodule MyAppWeb.ProductLive.Quick do
  use AshQuick.LiveView.QuickView,
    resource: MyApp.Catalog.Product,
    list: [fields: [:name, :price]],
    details: [fields: [:name, :price, :inserted_at]]
end
```

```elixir
# lib/my_app_web/router.ex, inside the :ash_quick live session
quick_view "/products", MyAppWeb.ProductLive.Quick
```

The extension adds columns (`version`, the timestamps and who wrote the
record), so generate the migration and read it before running it. Then grant
`/products` in your access control. `mix ash_quick.gen.quick_view` writes the
QuickView, its route and its grant for you.

## Guides

Getting started:

- [Installation](guides/installation.md): the installer, wiring by hand,
  configuration, assets, the live session.
- [Resources](guides/resources.md): what the extension adds, what a resource
  must have, generators.

Using it:

- [Versioning and audit](guides/versioning-and-audit.md): the optimistic
  lock every write takes, and the audit trail.
- [Lists](guides/lists.md): page size, sorting and filtering.
- [Forms](guides/forms.md): inputs, errors, full-page actions and files an
  action produces.
- [Authorization](guides/authorization.md): policies, surfaces and the route
  gate.
- [Localization](guides/localization.md): translations, labels, dates and
  money, timezones and right-to-left pages.
- [Storage](guides/storage.md): S3, local disk, and a private bucket.
- [Production](guides/production.md): error reporting, telemetry, checking a
  host in CI, optional dependencies.
- [Testing](guides/testing.md): asserting on pages and testing prints.

The moduledocs are the reference: `AshQuick` for every section of the
resource DSL, `AshQuick.LiveView.QuickView` for every page option and
`AshQuick.Config` for every configuration key.

## What the host implements

Each seam is a behaviour, a `use` macro or a resource, and its moduledoc
says what it takes.

- `AshQuick.Scope`: the actor, tenant, real actor, IP, timezone and locale.
- The audit store: an Ash resource the audit rows are written to
  (`AshQuick.Audit.Store`).
- `AshQuick.Storage`: where uploads and exports live.
- `AshQuick.AccessControl`: which routes a scope may open.
- `AshQuick.Nav`: the sidebar and the apps grid.
- `AshQuick.PrintTemplate`: the HTML a printing action renders.
- `AshQuick.ReadOnlyFields.Check`: who may write a read-only field.

## The example app

`example/` is a small Phoenix and AshPostgres application that hosts this
library from the checkout it sits in. It is where the paths that need a host
are tested, and it doubles as a demo:

```console
$ cd example
$ mix setup
$ mix phx.server   # http://localhost:4000, sign in at /login
```

`example/README.md` lists the seeded users and which seam is wired where.

## Status

Extracted from a production application. Not on Hex yet.
