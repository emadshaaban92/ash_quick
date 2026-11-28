# Installation

## The installer

```elixir
def deps do
  [{:ash_quick, github: "emadshaaban92/ash_quick"}]
end
```

```console
$ mix igniter.install ash_quick
```

That writes everything the rest of this guide describes: the configuration
block, a placeholder for Tower's reporter, the audit store with its domain and
migration, a starter nav and access control, the router import, the formatter
entries, the supervised `AshQuick`, the Tailwind source line and the LiveSocket
wiring in `app.js`. It also writes the shell the QuickViews are served in: a
scope module (`MyApp.Scope`), the live session's stages
(`MyAppWeb.QuickSession`), a layout with the top bar, the apps grid, the
sidebar and the impersonation banner (`MyAppWeb.QuickLayouts`), and a live
session `:ash_quick` in the router that runs `AshQuick.LiveView.Mount` first
and `AshQuick.LiveView.RouteGate` last. Running it again changes only what is
missing. `Mix.Tasks.AshQuick.Install` says how it treats a router that already
has live sessions.

The live session is an `ash_authentication_live_session` when the router uses
AshAuthentication, which puts the signed-in user on the socket ahead of the
mount, and a signed-out reader is sent to its `/sign-in`. When the actor
resource is not `User`, the installer sets `config :ash_quick, actor_assign:`
to the assign AshAuthentication fills (`:current_account` for `Account`). Any
other router needs a stage of its own that assigns `@current_user` first, and
a sign-in page outside the live session at the generated stages'
`@sign_in_path`; until it has the stage, every QuickView sends its reader to
sign in.

The audit store and the access control it writes both refuse until told
otherwise. The store's policies forbid every create and read except AshQuick's
own writes, which skip authorization, so say in its `:read` policy who may read
the trail. The access control grants no route until its `role/1` reads a role
off your scope and that role's `routes_for_role/1` clause lists the route.

The rest of this guide is what the installer does and why, for reading the
diff or wiring it by hand.

## PostgreSQL

On AshPostgres, AshQuick supports PostgreSQL 17 or later, and the repo should
say so, because AshPostgres writes SQL for the version the repo declares rather
than the one it connects to:

```elixir
# lib/my_app/repo.ex
def min_pg_version, do: %Version{major: 17, minor: 0, patch: 0}
```

Declaring less turns off what versioning relies on for `Ash.update_many/4`: the
single `MERGE` that locks each loaded record. Below it, each record falls back
to a bulk write that needs `strategy: [..., :stream]`.

## Configuration

Configuration lives under the `:ash_quick` key in `config/config.exs`, **not
`runtime.exs`**:

```elixir
config :ash_quick,
  endpoint: MyAppWeb.Endpoint,
  actor_resource: MyApp.Accounts.User,
  audit_resource: MyApp.AuditLog,
  nav: MyAppWeb.Nav,
  storage: MyApp.Uploads.ObjectStore,
  gettext: MyAppWeb.Gettext,
  error_translator: {MyAppWeb.CoreComponents, :translate_error},
  timezone: "Etc/UTC"
```

`:endpoint` and `:actor_resource` are read with `Application.compile_env/2`,
because resources bake them in while they compile: the endpoint becomes each
resource's PubSub publications, the actor resource becomes its `inserted_by` /
`updated_by` relationships. Declared in `runtime.exs`, a release would load
them long after the resources were built against `nil`. `compile_env` turns
that into a refusal to boot. Everything else is read at runtime and may move.

`AshQuick.Config` documents every key.

## Assets

Every component AshQuick draws is written in daisyUI 5 classes (`btn`, `menu`,
`modal`, `bg-base-100`), and a stylesheet without the plugin renders every
QuickView unstyled, with no error. An application `mix phx.new` 1.8 generated
loads it already, from a `:daisyui` dependency (`sparse: "packages/bundle"`)
that esbuild and Tailwind find through `NODE_PATH`; the installer warns when
`app.css` does not:

```css
/* assets/css/app.css */
@plugin "daisyui/packages/bundle/daisyui";
```

An app that vendors `daisyui.js` into `assets/vendor` writes
`@plugin "../vendor/daisyui";` instead.

Without the `@source` line every QuickView renders unstyled too: the library's
classes live in its own `lib/`, which the host's Tailwind build does not scan
by default.

```css
/* assets/css/app.css */
@source "../../deps/ash_quick/lib/**/*.*ex";
```

Keep the `phx-submit-loading` variant a new Phoenix app's `app.css` defines.
The action modal's spinner hangs on it, and so does every control in the modal
going still while the action runs. The installer adds it when it is missing.

```css
@custom-variant phx-submit-loading (.phx-submit-loading&, .phx-submit-loading &);
```

In `app.js`, pass the LiveSocket's options through `withAshQuick` and attach
the socket once it is built. The options themselves stay as they are:

```javascript
// assets/js/app.js
import {LiveSocket} from "phoenix_live_view"
import {withAshQuick, attachAshQuick} from "ash_quick"

const liveSocket = new LiveSocket("/live", Socket, withAshQuick({
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks},
}))
attachAshQuick(liveSocket)
```

`withAshQuick` adds what AshQuick needs to the options it is given:

- The tab's identity, which the tab mints for itself, and its impersonation
  token join the connect params on every connect. They are the unit
  `AshQuick.BrowserSessionPresence` registers and the one its `revoke/1` cuts
  an impersonation off at. `params` may be an object or a function; the host's
  own keys are kept.
- The library's colocated hooks join `hooks`.
- `S3` joins `uploaders`: the client uploader that sends a picked file to the
  presigned `PUT` `AshQuick.Storage.S3` hands out (see the
  [Storage guide](storage.md)).

A hook or uploader of the host's own under the same name as one of AshQuick's
replaces it.

`attachAshQuick` listens for the events the server pushes: starting and
ending an impersonation, which reconnects every socket it was given, the `lang`
and `dir` the connected mount pushes (see the
[Localization guide](localization.md)), the PDF a printing action sends, which
it saves or opens the print dialog on, and the file an action marked for
download (see the [Forms guide](forms.md)), which it saves. Its listeners are
registered once per page, however many times it is called.

`ash_quick` resolves through the esbuild `NODE_PATH` a Phoenix 1.8 app
already sets, which holds both `deps/` (where the package is) and
`Mix.Project.build_path()` (where compiling AshQuick writes its colocated
hooks). So AshQuick has to be compiled before the assets are built, as a
Phoenix 1.8 app's `assets.build` alias already does.

## Router and formatter

```elixir
# lib/my_app_web/router.ex
import AshQuick.LiveView.Router
```

```elixir
# .formatter.exs
import_deps: [:ash, :ash_quick]
```

`import_deps` picks up `quick_view/3` and the DSL's `locals_without_parens`, so
the declarations format without parentheses.

If the project runs `Spark.Formatter` with a `section_order`, add `:ash_quick`
to it. Sections it does not name sort last, which would push `ash_quick`
below `pub_sub` on every resource that writes one:

```elixir
config :spark, :formatter,
  "Ash.Resource": [
    section_order: [..., :actions, :policies, :ash_quick, :pub_sub]
  ]
```

`AshQuick.LiveView.Router` says which routes `quick_view/3` writes and how
`:only` and `:except` pick from them.

## Supervision tree

`AshQuick` goes in the application's tree, after the PubSub server and before
the endpoint. It starts every process the library runs under one supervisor,
`AshQuick.Supervisor`: the register of signed-in tabs, the record of ended
impersonations, and the sweeper that deletes old exports. Leaving it out costs
those and nothing else: the mount warns once per navigation and serves the
page, the Live Users console fails, and exports on local disk are never
deleted.

```elixir
children = [
  {Phoenix.PubSub, name: MyApp.PubSub},
  AshQuick,
  MyAppWeb.Endpoint
]
```

It rides the PubSub server the configured `:endpoint` names in its own
configuration. A host whose endpoint is configured under another application's
name than its own passes it: `{AshQuick, pubsub_server: MyApp.PubSub}`.

## The live session

`AshQuick.LiveView.Mount` goes **first** in the live session's `on_mount`. It
resolves the tab's impersonation and reads the connection's address, and the
host's scope stage is what consumes both. `AshQuick.LiveView.RouteGate` goes
**last**, once there is a scope and a signed-out visitor has been sent to sign
in:

```elixir
live_session :authenticated,
  layout: {MyAppWeb.Layouts, :app},
  on_mount: [
    AshQuick.LiveView.Mount,
    {MyAppWeb.UserAuth, :assign_scope},
    {MyAppWeb.UserAuth, :require_user},
    AshQuick.LiveView.RouteGate
  ] do
  quick_view "/products", MyAppWeb.ProductLive.Quick
end
```

The gate is what makes the access control binding; the
[Authorization guide](authorization.md) says what it refuses.

QuickView sets no layout of its own; the `live_session` does. The installer's
is `MyAppWeb.QuickLayouts`, drawn from three components a layout of your own
can place too: `AshQuick.LiveView.Components.Sidebar`, `NavGrid` and
`ImpersonationBanner`. They read `@scope`, and the sidebar `@current_path`,
which the generated `MyAppWeb.QuickSession` keeps current with a
`handle_params` hook.

A QuickView has no dead render of its own: until the socket connects it draws
a spinner inside the layout, and every page, list or details, is drawn by the
connected mount. A full page load shows that spinner briefly, a navigation
within the `live_session` does not, and a browser with JavaScript off sees
nothing else. A QuickView that defines its own `render/1` draws what it likes
then, but from no data: nothing is loaded until the socket connects.

## Next

- [Resources](resources.md): put the extension on a resource and generate its
  page.
- [Production](production.md): name an error reporter before you deploy.
