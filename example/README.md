# AshQuick example app

A small Phoenix and AshPostgres app that uses
[AshQuick](https://github.com/emadshaaban92/ash_quick) from the checkout it
is in (`{:ash_quick, path: ".."}`).

Its main job is to be a real app for the tests. The library has no Repo, no
endpoint and no router, so its own test suite runs on ETS. Some things can
only be tested inside a real app:

* the optimistic lock on **AshPostgres**: as a `before_action` filter, in
  an atomic `UPDATE`, and in an `update_many` `MERGE`;
* the audit row written **in the same transaction** as the write it
  records, so a store that refuses the row rolls the write back;
* a presign that **takes over** an arriving upload through the storage
  module;
* a QuickView **rendered from start to finish** behind a session: the list,
  the generated form, a row action, and a control missing because a policy
  forbids it.

It also works as a demo. It is kept small, so that a failing test points at
one thing.

## Running it

You need PostgreSQL 17 or later, reachable as `db`, with an `admin`/`admin`
superuser (see `config/dev.exs`).

```console
$ mix setup          # deps, Localize locale data, database, assets, seed data
$ mix phx.server     # http://localhost:4000
```

Sign in at `/login`. There are no passwords, only five seeded users:

| User | Role | Store | Sees |
|---|---|---|---|
| `admin@example.test` | `:admin` | none | everything, including impersonation and the audit log |
| `editor@example.test` | `:editor` | none | the catalog and the upload register; no users, no audit log |
| `viewer@example.test` | `:viewer` | none | the catalog, read-only |
| `nora@example.test` | `:editor` | Northwind Online | that shop's products, and no others |
| `sam@example.test` | `:editor` | Southgate Supply | that shop's products, and no others |

Sign in as each user to see what `ExampleWeb.AccessControl` and the
resources' policies do to a page. The apps grid, the sidebar, the "New"
button and the row actions all change with the role, and none of that is
written in a view.

The last two users show multitenancy. They have the same role and open the
same page, but see different rows, and nothing on `/products` mentions a
store. `Example.Scope` passes the reader's store as the Ash tenant, and
`Catalog.Product` declares `multitenancy` over it. A reader with no store
sees every shop's products, because that resource sets `global? true`.

`mix ash.reset` drops the database, creates it again and seeds it.

## Running the tests

```console
$ mix test
```

The Arabic tests need Localize's Arabic data. `mix setup` downloads it into
`priv/localize`, which is not committed. If your checkout was set up before
that step existed, run `mix localize.download_locales` once.

The tests are in three places:

* `test/ash_quick/` holds the library tests that need a real app:
  versioning, the audit transaction and the presign.
* `test/example_web/` holds the page tests. Each one uses a QuickView the
  way a person does, for each role. They cover the nav and access control,
  activation, the details page, forms and the optimistic lock,
  impersonation, liveness, locale, bulk actions, lists and export, uploads,
  and tenant isolation. They use `ExampleWeb.FeatureCase`, which is
  `PhoenixTest` plus a few helpers: `ExampleWeb.QuickViewHelpers` for
  QuickView pages, and `ExampleWeb.Sessions` for the browser tab id that
  impersonation needs.
* `test/browser/` runs pages in a real Chromium, for things only a browser
  does: AshQuick's hooks, the picker's keyboard handling, focus, and
  right-to-left layout. They use `ExampleWeb.BrowserCase` (the same
  `PhoenixTest` calls, through `phoenix_test_playwright`). They are tagged
  `:playwright` and a plain `mix test` skips them.

These tests are most of the library's test suite, because the package
itself has no router, endpoint or session to run them against.

The browser tests need Node.js:

```console
$ npm ci --prefix assets
$ (cd assets && npx playwright install chromium)
$ MIX_ENV=test mix assets.build
$ mix test --only playwright
```

## What is set up where

| AshQuick needs | In this app |
|---|---|
| `AshQuick.Scope` | `Example.Scope`: actor, real actor, impersonation flag, request IP, locale and tenant. |
| Audit store | `Example.Accounts.AuditLog`, set for the whole app as `:audit_resource`. |
| `AshQuick.Storage` | `Example.Uploads.ObjectStore`: its own bucket, plus all three lifecycle callbacks. It holds arriving uploads in `Example.Uploads.Quarantine`. |
| `AshQuick.AccessControl` | `ExampleWeb.AccessControl`: one route list per role. |
| `AshQuick.Nav` | `ExampleWeb.Nav`: the sidebar and the apps grid. |
| Actor resource | `Example.Accounts.User`, so it gets the `:impersonate` action. |
| Read-only field check | `Example.Checks.RoleIsAdminOnly`, for the user's `:role`. |

The resources cover the kinds of record a page has to show:

* `Catalog.Brand`: a plain record.
* `Catalog.Category`: a tree that points at itself, with a private
  attachment.
* `Catalog.Product`: relationships, `Money`, long text, a list of atoms and
  a list of embedded attachments.
* `Catalog.PriceChange`: an append-only log with only half of the
  bookkeeping fields.
* `Catalog.Store`: the tenant the other resources are split by. It is not
  multitenant itself.

## Left out on purpose

* **No authentication library.** `ExampleWeb.UserAuth` only reads a
  `user_id` from the session. Authentication is your app's job, and a real
  one would hide what this app is here to show.
* **No `chromic_pdf`.** Printing needs Chrome on the machine, so no action
  in the app uses `AshQuick.Print`. The tests do print, through
  `Example.Test.Printable` and the renderer set in `config/test.exs`, which
  returns the template's HTML. Export is on (`exceed` and `nimble_csv`), so
  every list has a working Excel and CSV menu.
* **Nothing releases a quarantined upload on a schedule.** There is no
  worker and no scanner here. A real app's pipeline would call
  `Example.Uploads.ObjectStore.release!/1`.
* **No `config/runtime.exs`.** This app is for tests and local demos. It is
  never deployed.
