# Storage

Attachments and exports live wherever `config :ash_quick, storage:` points:
a module implementing `AshQuick.Storage`, which says where objects live, how
a browser reads one and where it sends a picked file. Three ship with
AshQuick:

| Module | Fits |
|---|---|
| `AshQuick.Storage.S3` (the default) | a bucket the browser can reach: it reads from a presigned or public URL and uploads with a presigned `PUT` |
| `AshQuick.Storage.Local` | one node, or several sharing a volume |
| `AshQuick.Storage.S3.Proxy` | a bucket only the application can reach |

A host module that adds the optional lifecycle callbacks (routing an arriving
upload, withholding an object that is not servable yet) does
`use AshQuick.Storage.Local` or `use AshQuick.Storage.S3.Proxy`, which
delegates the rest, or implements `AshQuick.Storage` itself. The
`AshQuick.Storage` moduledoc documents the contract, the bucket policy it
assumes and who is asking.

## S3

`AshQuick.Storage.S3` hands the browser the bucket itself, so the bucket's
CORS rules must allow a `PUT` with a `Content-Type` header from the
application's origin, and the LiveSocket needs the `S3` uploader that
`withAshQuick` adds (see the [Installation guide](installation.md)). Its
configuration keys are in `AshQuick.Config`, and the module documents the
CORS rules and S3-compatible stores.

AshQuick does not delete exports from a bucket: give the bucket a lifecycle
rule that expires objects under `exports/`, kept above an hour, the life of an
export's download link. The same goes for `AshQuick.Storage.S3.Proxy`.

## Local disk

`AshQuick.Storage.Local` stores attachments and exports on the server's own
disk, for an application on one node, or on several that share a volume. The
host backs that directory up. Uploads come over the LiveView socket and files
are read back through a plug at the application's own origin, so there is no
bucket, no CORS and nothing to add to a Content Security Policy.

```elixir
# config/config.exs
config :ash_quick, storage: AshQuick.Storage.Local

# config/runtime.exs
config :ash_quick, AshQuick.Storage.Local,
  root: "/var/lib/my_app/uploads",
  endpoint: MyAppWeb.Endpoint
```

```elixir
# lib/my_app_web/router.ex, outside any pipeline
forward "/ash_quick/files", AshQuick.Storage.Local.Plug
```

A `public/*` file is served to anyone with its path. Any other file needs the
token on its link: a `Phoenix.Token` signed with the endpoint's secret, naming
that one key and expiring after an hour by default (`:expires_in`). Like a
presigned URL, the link works for whoever holds it until then. Files a
browser would run, such as HTML or SVG, are sent as downloads, and every
response is sandboxed and `nosniff`. A key that could reach outside `:root`
is refused. `:at` moves the plug off `/ash_quick/files`. Set these options in
configuration, not on the forward: the links are built from it.
`mix ash_quick.check` reports a router that does not forward `:at` to the
plug, or forwards it inside a pipeline.

A host that wants the lifecycle callbacks on disk storage writes its own module
with `use AshQuick.Storage.Local`, which delegates the rest, and points
`:storage` at it.

Exports on disk are deleted for you: `AshQuick.Storage.Sweeper`, started by
the `AshQuick` entry in the supervision tree, removes every file under
`exports/` older than `:export_retention` (a day by default, `nil` to keep
them). Keep it above an hour, the life of an export's download link. Nothing
else is deleted: a replaced attachment stays where it was.

## A bucket only the app can reach

`AshQuick.Storage.S3` hands the browser the bucket itself: a presigned or
public bucket URL to read a file from, and a presigned `PUT` to upload one.
When the bucket sits on a private network, or refuses every request that is
not signed with the application's credentials, use `AshQuick.Storage.S3.Proxy`
instead. It keeps objects in the same kind of bucket, but every link it hands
out points at a plug on the application's origin, which reads the object from
the bucket and streams it on. Uploads come over the LiveView socket and the
server writes them to the bucket, so the browser never talks to it: no bucket
policy, no CORS and nothing to add to a Content Security Policy.

```elixir
# config/config.exs
config :ash_quick, storage: AshQuick.Storage.S3.Proxy

# config/runtime.exs
config :ash_quick, AshQuick.Storage.S3.Proxy,
  bucket: "my-app-uploads",
  endpoint: MyAppWeb.Endpoint
```

```elixir
# lib/my_app_web/router.ex, outside any pipeline
forward "/ash_quick/files", AshQuick.Storage.S3.Proxy.Plug
```

Links work as they do for `AshQuick.Storage.Local`: a `public/*` file by its
path, any other file with the `Phoenix.Token` on its link, and runnable types
sent as downloads. The plug reads the bucket in ranged chunks of
`:chunk_size` bytes (5 MiB by default), so a large file is never held in
memory whole, and it answers a single `Range` request with `206`, so a video
can seek. Every byte passes through the application, and an upload's write to
the bucket holds the page until it finishes, so keep `AshQuick.Storage.S3` for
a bucket the browser can reach. A host module that adds the lifecycle
callbacks does `use AshQuick.Storage.S3.Proxy`. `mix ash_quick.check` holds
the router to the forward as it does for local disk.
