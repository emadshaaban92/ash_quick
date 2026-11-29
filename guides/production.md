# Production

## Error reporting

Some errors a page can explain to the user: a validation error, a stale
record, a refused permission or a missing record. For any other error, the
user sees a generic message, and the error is reported through
[Tower](https://hexdocs.pm/tower). Tower is a required dependency of
AshQuick.

Tower's default reporter keeps the last 50 events in memory and sends them
nowhere. So set a reporter that delivers them. Each reporter is its own
package, listed under
[Tower's reporters](https://hexdocs.pm/tower/Tower.html#module-reporters):

```elixir
config :tower, reporters: [TowerSentry]
```

The installer writes `reporters: [Tower.EphemeralReporter]` as a
placeholder. `mix ash_quick.check` reports `unconfigured_error_reporter`
until you replace it. `reporters: []` counts as a choice, for example in a
test environment, and is not reported.

## Telemetry

AshQuick emits `:telemetry` events for what its pages do. You can time and
count them with the tools you already use, such as `Telemetry.Metrics`, a
reporter or a log handler.

- Spans: page loads, list reads, form saves, bulk runs, exports, prints,
  audit writes and storage calls.
- Single events: route gate refusals and missing translations.

`AshQuick.Telemetry` lists each event with its measurements and metadata.

```elixir
# in MyAppWeb.Telemetry's metrics/0
summary("ash_quick.list.read.stop.duration",
  unit: {:native, :millisecond},
  tags: [:resource]
),
counter("ash_quick.route_gate.refused.system_time", tags: [:outcome])
```

## Checking your app in CI

AshQuick's verifiers check one resource at a time, when it compiles. They
cannot check a rule that involves two resources, or anything about the
router, the nav or the access control. `mix ash_quick.check` checks those:

```console
$ mix ash_quick.check           # report, exit 0
$ mix ash_quick.check --strict  # report, exit 1 on any defect
```

Use `--strict` in CI once your project has no defects. Advisories never
make it fail.

Some of the things it reports:

- two resources that publish on the same liveness prefix;
- a QuickView routed with a plain `live/3`;
- a QuickView in a live session without `AshQuick.LiveView.RouteGate`;
- a control that leads to a route that `:only` or `:except` left out;
- a nav path that no route serves;
- a granted route that no nav entry links to;
- a storage plug that the router does not forward to;
- Tower's reporters left at the default.

Some checks compare the nav, the router and the access control. They need
the full set of routes that any role can open, and only your app knows
that. Implement the optional `c:AshQuick.AccessControl.all_routes/0` to
provide it. Without it, those checks are reported as not run. They do not
pass silently.

If the check reports something you have decided to keep, record that in
configuration:

```elixir
config :ash_quick,
  check: [exempt: [unroutable_action: ["/file_objects/:id/reference"]]]
```

`AshQuick.Check` documents every check and what an exemption names.

## Optional dependencies

Each optional dependency turns one feature on. Without it, the feature is
simply not there.

| Dependency | What it turns on |
|---|---|
| `exceed` | Excel export |
| `nimble_csv` | CSV export |
| `chromic_pdf`, `merge_pdf` | Printing (`AshQuick.Print`) |
| `ex_aws`, `ex_aws_s3` | `AshQuick.Storage.S3` (the default storage) and `AshQuick.Storage.S3.Proxy` |
| `ex_money` | Showing `Money` values |
| `localize` | Formatting dates, times and money for the locale |

**Export.** The Export menu offers Excel when `exceed` is installed and CSV
when `nimble_csv` is installed (`AshQuick.Config.export_formats/0`). An app
that only wants CSV adds only `nimble_csv`. With neither, lists have no
Export button.

**Printing.** There is no switch for printing. An action that uses
`AshQuick.Print` needs ChromicPDF. Without it, a resource with such an
action does not compile, unless you set your own `AshQuick.PdfRenderer` as
`:pdf_renderer`. A test suite with no Chrome does that, to read what a
print says.

**S3.** If you point `:storage` at your own module, or at
`AshQuick.Storage.Local`, the ExAws libraries are never loaded.
