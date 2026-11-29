# Storage

Attachments and exports are kept wherever `config :ash_quick, storage:`
points. The value is a module that implements `AshQuick.Storage`. It
decides where files are kept, how a browser reads one, and where a browser
sends an upload. AshQuick comes with three:

| Module | Use it for |
|---|---|
| `AshQuick.Storage.S3` (the default) | a bucket the browser can reach |
| `AshQuick.Storage.Local` | the server's disk, on one node or on several that share a volume |
| `AshQuick.Storage.S3.Proxy` | a bucket only your app can reach |

`AshQuick.Storage` has optional callbacks for an upload's lifecycle, such
as routing an upload when it arrives, or holding back a file that is not
ready to be served. To add them, write your own module with
`use AshQuick.Storage.Local` or `use AshQuick.Storage.S3.Proxy`, which
handles everything else, and point `:storage` at it. You can also implement
`AshQuick.Storage` from scratch. Its moduledoc documents the callbacks and
the bucket policy it expects.

## S3

With `AshQuick.Storage.S3`, the browser talks to the bucket directly. It
reads a file from a presigned or public URL and uploads with a presigned
`PUT`. So you need two things:

- CORS rules on the bucket that allow a `PUT` with a `Content-Type` header
  from your app's origin;
- the `S3` uploader on the LiveSocket, which `withAshQuick` adds (see the
  [Installation guide](installation.md)).

The configuration keys are in `AshQuick.Config`. The module's own doc covers
the CORS rules and S3-compatible stores.

AshQuick does not delete exports from a bucket. Add a lifecycle rule to the
bucket that expires objects under `exports/`. Keep them for more than an
hour, because an export's download link works for an hour. The same applies
to `AshQuick.Storage.S3.Proxy`.

## Local disk

`AshQuick.Storage.Local` keeps attachments and exports on the server's
disk. Uploads come over the LiveView socket, and files are served by a plug
on your app's own origin. So there is no bucket, no CORS, and nothing to
add to a Content Security Policy. Backing up the directory is up to you.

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

Who can read a file:

- A `public/*` file is served to anyone who has its path.
- Any other file needs the token on its link. The token is a
  `Phoenix.Token` signed with the endpoint's secret. It names that one file
  and expires after an hour by default (`:expires_in`). Like a presigned
  URL, the link works for anyone who has it until then.

How files are kept safe:

- A file a browser would run, such as HTML or SVG, is sent as a download.
- Every response is sandboxed and sent with `nosniff`.
- A key that could reach outside `:root` is refused.

`:at` moves the plug away from `/ash_quick/files`. Set these options in
configuration, not on the `forward`, because the links are built from the
configuration. `mix ash_quick.check` reports a router that does not forward
`:at` to the plug, or that forwards it inside a pipeline.

Exports on disk are deleted for you. `AshQuick.Storage.Sweeper`, which the
`AshQuick` entry in your supervision tree starts, removes every file under
`exports/` that is older than `:export_retention`. The default is a day,
and `nil` keeps exports forever. Keep it above an hour, because an export's
download link works for an hour. Nothing else is deleted: a replaced
attachment stays on disk.

## A bucket only your app can reach

Use `AshQuick.Storage.S3.Proxy` when the browser cannot reach the bucket:
the bucket is on a private network, or it refuses every request that is not
signed with your app's credentials.

The files are kept in the same kind of bucket, but the browser never talks
to it. Every link points at a plug on your app's origin, which reads the
file from the bucket and streams it. Uploads come over the LiveView socket,
and the server writes them to the bucket. So there is no bucket policy, no
CORS, and nothing to add to a Content Security Policy.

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

Links work as they do for `AshQuick.Storage.Local`: a `public/*` file by
its path, any other file with the token on its link, and files a browser
would run sent as downloads. `mix ash_quick.check` checks the `forward` in
the same way too.

The plug reads the bucket in chunks of `:chunk_size` bytes (5 MiB by
default), so a large file is never held in memory all at once. It answers a
single `Range` request with `206`, so a video can seek.

The cost is that every byte passes through your app, and an upload blocks
its page until the write to the bucket finishes. If the browser can reach
the bucket, use `AshQuick.Storage.S3`.
