# Production

## Error reporting

An error a page cannot explain — anything but a validation, a stale record, a
refused permission or a missing record — is shown to the person as a generic
sentence and reported through [Tower](https://hexdocs.pm/tower), which comes
with AshQuick. Tower's default reporter keeps the last 50 events in memory and
sends them nowhere, so name one that delivers them; each is a package of its
own, listed under
[Tower's reporters](https://hexdocs.pm/tower/Tower.html#module-reporters):

```elixir
config :tower, reporters: [TowerSentry]
```

The installer writes `reporters: [Tower.EphemeralReporter]` here as a
placeholder, and `mix ash_quick.check` reports `unconfigured_error_reporter`
until it is replaced. `reporters: []` is taken as a decision (a test
environment, say) and is not reported.

## Telemetry

AshQuick emits `:telemetry` events for what its pages do, so a host can time
and count them with the tools it already uses (`Telemetry.Metrics`, a
reporter, a log handler): page loads, list reads, form saves, bulk runs,
exports, prints, audit writes and storage calls as spans, and route-gate
refusals and missing translations as single events. `AshQuick.Telemetry`
lists each event with its measurements and metadata.

```elixir
# in MyAppWeb.Telemetry's metrics/0
summary("ash_quick.list.read.stop.duration",
  unit: {:native, :millisecond},
  tags: [:resource]
),
counter("ash_quick.route_gate.refused.system_time", tags: [:outcome])
```

## Checking a host in CI

A Spark verifier sees one resource's DSL and refuses to compile it if something
would fail at request time. A fact spanning two resources, and anything about
the router, the nav or the access control, is outside that by construction.
`mix ash_quick.check` checks those:

```console
$ mix ash_quick.check           # report, exit 0
$ mix ash_quick.check --strict  # report, exit 1 on any defect
```

Run it with `--strict` in CI once a project reaches zero defects. Advisories
never fail it. It reports, among others: two resources publishing on one
liveness prefix, a QuickView routed with a plain `live/3` or in a live session
without `AshQuick.LiveView.RouteGate`, a control leading to a route `:only` or
`:except` left out, a nav path no route serves, a granted route with no link,
a storage plug not forwarded, and Tower's reporters left at the default.

The checks across the nav, the router and the access control need the set of
routes *some* role holds, which only the host can enumerate: implement the
optional `c:AshQuick.AccessControl.all_routes/0`. Without it they are reported
as not run, rather than passing for want of anything to compare against.

A divergence the application has decided to keep is recorded rather than
silenced with a flag:

```elixir
config :ash_quick,
  check: [exempt: [unroutable_action: ["/file_objects/:id/reference"]]]
```

`AshQuick.Check` documents every check and what it keys an exemption on.

## Optional dependencies

Each one turns a feature on; without it the feature is absent rather than
broken.

| Dependency | What it enables |
|---|---|
| `exceed`, `nimble_csv`, `briefly` | Excel export (`exceed`), CSV export (`nimble_csv`); either needs `briefly` |
| `chromic_pdf`, `merge_pdf` | Printing (`AshQuick.Print`) |
| `ex_aws`, `ex_aws_s3` | `AshQuick.Storage.S3`, the default object store, and `AshQuick.Storage.S3.Proxy` |
| `ex_money` | Rendering `Money` values |
| `localize` | Locale-aware date, time and money formatting |

Export is feature-detected at runtime (`AshQuick.Config.export_formats/0`),
one format at a time: the Export menu offers Excel with `exceed` and CSV with
`nimble_csv`, so a host that wants only CSV adds only `nimble_csv`. Both are
written through a temporary file from `briefly`; without it, or without
either format's library, the list has no Export control.

Printing has no control of its own: an action that carries `AshQuick.Print`
needs ChromicPDF, and a resource with the `AshQuick` extension does not
compile with such an action until it is there, unless the host names its own
`AshQuick.PdfRenderer` as `:pdf_renderer` (a test suite with no Chrome does,
to read what a print says).

A host that points `:storage` at its own object store, or at
`AshQuick.Storage.Local`, never loads the ExAws ones.
