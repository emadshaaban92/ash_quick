# AshQuick

Declarative CRUD LiveViews for [Ash](https://hexdocs.pm/ash) resources.

Add `extensions: [AshQuick]` to a resource, write a module that calls
`use AshQuick.LiveView.QuickView`, and mount it in the router with
`quick_view/3`. The resource then has a list page, a details page, and create
and update forms. These come with filtering, sorting, pagination,
relationship pickers, Excel and CSV export, printing, optimistic locking, an
audit trail and live updates.

## Installation

```elixir
def deps do
  [{:ash_quick, github: "emadshaaban92/ash_quick"}]
end
```

```console
$ mix igniter.install ash_quick
```

The installer sets up everything the pages need: the configuration, the audit
store and its migration, a starter nav and access control, the scope, the
live session and the asset wiring. The
[Installation guide](guides/installation.md) lists what it writes and shows
how to do each step by hand.

AshQuick needs PostgreSQL 17 or later with AshPostgres. Its components use
[daisyUI](https://daisyui.com) 5 classes.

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
record). Generate the migration and read it before you run it. Then grant
`/products` in your access control.

`mix ash_quick.gen.quick_view` writes the QuickView, its route and its grant
for you.

## Guides

Getting started:

- [Installation](guides/installation.md): the installer, manual setup,
  configuration, assets and the live session.
- [Resources](guides/resources.md): what the extension adds, what a resource
  must have, and the generators.

Using it:

- [Versioning and audit](guides/versioning-and-audit.md): the optimistic
  lock on every write, and the audit trail.
- [Lists](guides/lists.md): page size, sorting and filtering.
- [Forms](guides/forms.md): inputs, errors, full-page actions and file
  downloads.
- [Authorization](guides/authorization.md): policies, surfaces and the route
  gate.
- [Localization](guides/localization.md): translations, labels, dates and
  money, timezones and right-to-left pages.
- [Storage](guides/storage.md): S3, local disk, and a private bucket.
- [Production](guides/production.md): error reporting, telemetry, checking
  your app in CI, and optional dependencies.
- [Testing](guides/testing.md): asserting on pages and testing prints.

The moduledocs are the reference:

- `AshQuick`: every section of the resource DSL.
- `AshQuick.LiveView.QuickView`: every page option.
- `AshQuick.Config`: every configuration key.

## What your app provides

Your app plugs into AshQuick in a few places. Each one is a behaviour, a
`use` macro or a resource, and its moduledoc says what it needs.

- `AshQuick.Scope`: the actor, tenant, real actor, IP, timezone and locale.
- `AshQuick.Audit.Store`: the Ash resource the audit rows are written to.
- `AshQuick.Storage`: where uploads and exports are kept.
- `AshQuick.AccessControl`: which routes a scope may open.
- `AshQuick.Nav`: the sidebar and the apps grid.
- `AshQuick.PrintTemplate`: the HTML a printing action renders.
- `AshQuick.ReadOnlyFields.Check`: who may write a read-only field.

## The example app

`example/` is a small Phoenix and AshPostgres app that uses this library from
the same checkout. Tests that need a real app run there, and it also works as
a demo:

```console
$ cd example
$ mix setup
$ mix phx.server   # http://localhost:4000, sign in at /login
```

`example/README.md` lists the seeded users and what is set up where.

## Status

Extracted from a production application. Not on Hex yet.
