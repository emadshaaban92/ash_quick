defmodule AshQuick.Check do
  @moduledoc """
  Finds mistakes in how an application uses AshQuick that the compiler
  cannot see. `mix ash_quick.check` runs it.

  A verifier sees one resource at a time. These checks look at things that
  involve two resources, the router, the nav, the access control or the
  application's configuration.

  ## Running it

      mix ash_quick.check           # report, exit 0
      mix ash_quick.check --strict  # report, exit 1 on any defect

  Without `--strict` the task only reports, so an application can adopt
  AshQuick step by step. Use `--strict` in CI once the report is clean.

  ## What it checks

  Resources, in the application's domains:

    * `:colliding_liveness_prefix` — two resources publish on the same
      topic, so each one's writes reach the other's pages.
    * `:missing_extension` — a resource without the `AshQuick` extension.
      **Advisory**: nothing is broken. The store of saved filters is left
      out.

  The router:

    * `:hand_routed_quick_view` — a QuickView routed with a plain `live/3`.
      It has no base path and raises on the first link it builds.
    * `:mislabelled_route` — `ash_quick` route metadata on a view that is
      not a QuickView, which puts the view in the nav as one.
    * `:stray_base_path` — a route served outside the base path it carries.
    * `:unroutable_show`, `:unroutable_action` — a control on the page leads
      to a route that `:only` or `:except` left out. Rows link to
      `<base>/<id>`, and a create redirects there. Every public update and
      destroy opens at `<base>/<id>/<action>`. (The New button is hidden
      when its route is not served, so it is never reported. See
      `AshQuick.LiveView.Router.served_shapes/2`.)
    * `:ungated_quick_view` — a QuickView in a live session whose `on_mount`
      does not run `AshQuick.LiveView.RouteGate`, and that does not declare
      the gate itself. The nav hides a route the access control does not
      grant, but without the gate anybody who types the URL still gets the
      page. The subject is the QuickView's base path. If you have a gate of
      your own, name it under `gates:` (see "A gate of your own" below).

  Resources and the router together:

    * `:unrouted_display_path` — a resource's `display` path that no
      QuickView over it serves with a details route. Its records are then
      named without a link.
    * `:ambiguous_display_path` — the actor resource is served with a
      details route at two or more paths and declares none of them, so a
      details header names its writers without a link. **Advisory**. Only
      the actor resource is checked.

  The nav, the router and the access control together:

    * `:unrouted_nav_path` — a nav path the router does not serve.
    * `:unrouted_grant` — a granted route the router does not serve.
    * `:linkless_route` — a granted route that no nav entry shows.
    * `:unreachable_entry` — a nav entry no role can reach.

  The last three need the list of every route some role has. They run only
  when the access control exports the optional
  `c:AshQuick.AccessControl.all_routes/0`. Otherwise the report lists them
  as not checked.

  The storage and the router together:

    * `:unserved_storage` — `:storage` is `AshQuick.Storage.Local` or
      `AshQuick.Storage.S3.Proxy` (or a module that `use`s one), but the
      router does not forward the store's `:at` path to its plug. Every
      attachment and export link then fails.
    * `:piped_storage` — the forward is inside a pipeline. A link's token is
      what opens a file, and a pipeline's `accepts` or sign-in check refuses
      requests the token should let through.

  The configuration:

    * `:unconfigured_error_reporter` — Tower's `:reporters` is still its
      default, `[Tower.EphemeralReporter]`. AshQuick reports the errors a
      page could not explain through Tower, and that reporter keeps them in
      memory only, so they are lost. `reporters: []` or any other list is
      your decision and is not reported. The check reads the configuration
      of the environment it runs in. The subject is `:tower`, so to keep the
      default in one environment, add
      `exempt: [unconfigured_error_reporter: [:tower]]` to that
      environment's config file.

  ## Advisory findings

  `--strict` fails on defects and ignores advisories. `:missing_extension`
  and `:ambiguous_display_path` are reported on every run and never fail it.

  ## Accepting a finding

  Name the subject under its check:

      config :ash_quick,
        check: [
          exempt: [
            # Only the upload code runs this action, so no page shows a
            # button for it.
            unroutable_action: ["/file_objects/:id/reference"]
          ]
        ]

  ## A gate of your own

  An application that refuses routes with its own `on_mount` stage, in place
  of `AshQuick.LiveView.RouteGate`, names that stage:

      config :ash_quick,
        check: [gates: [{MyAppWeb.UserAuth, :require_user}]]

  Write a stage as in `on_mount`: `{module, argument}`, or a module alone
  for `{module, :default}`. A QuickView whose session, or whose own
  `on_mount`, runs one of them is not reported as `:ungated_quick_view`.

  The check cannot see what the stage does. By naming it, you state that it
  refuses every path the access control does not grant, matched the way
  `AshQuick.LiveView.RouteGate.allowed?/3` matches.
  """

  alias AshQuick.Check.Display
  alias AshQuick.Check.ErrorReporting
  alias AshQuick.Check.Finding
  alias AshQuick.Check.Nav
  alias AshQuick.Check.Report
  alias AshQuick.Check.Resources
  alias AshQuick.Check.Routing
  alias AshQuick.Check.Storage
  alias AshQuick.Nav.Info

  @doc """
  Runs every check and returns an `AshQuick.Check.Report`.

  ## Options

    * `:domains` — the domains whose resources are checked. Defaults to the
      ones `:otp_app` registers.
    * `:otp_app` — the application to read `:ash_domains` from. Without
      either option, no resource is checked, and the report lists the
      resource checks as not checked.
    * `:nav` — the nav module. Defaults to the configured one.
    * `:router` — defaults to the router the nav declares.
    * `:access_control` — defaults to the one the nav declares.
    * `:actor_resource` — defaults to the configured `:actor_resource`.
    * `:exempt` — `[check_name: [subject]]`. Defaults to the configured
      `:check, :exempt`.
    * `:gates` — your own route gates, as `on_mount` stages. Defaults to the
      configured `:check, :gates`.
    * `:tower_reporters` — Tower's reporters. Defaults to the configured
      `:reporters` of `:tower`.
  """
  @spec run(keyword()) :: Report.t()
  def run(opts \\ []) do
    nav = Keyword.get_lazy(opts, :nav, &AshQuick.Config.nav/0)
    router = Keyword.get_lazy(opts, :router, fn -> Info.router(nav) end)
    access_control = Keyword.get_lazy(opts, :access_control, fn -> Info.access_control(nav) end)

    [
      Resources.run(domains(opts)),
      Routing.run(router, Keyword.get_lazy(opts, :gates, &AshQuick.Config.check_gates/0)),
      Display.run(
        domains(opts),
        router,
        Keyword.get_lazy(opts, :actor_resource, &AshQuick.Config.actor_resource/0)
      ),
      Nav.run(nav, router, access_control),
      Storage.run(router),
      opts
      |> Keyword.get_lazy(:tower_reporters, &ErrorReporting.configured_reporters/0)
      |> ErrorReporting.run()
    ]
    |> Enum.reduce(%Report{}, fn {findings, skipped}, report ->
      %Report{
        findings: report.findings ++ findings,
        skipped: report.skipped ++ skipped
      }
    end)
    |> exempt(Keyword.get_lazy(opts, :exempt, &AshQuick.Config.check_exemptions/0))
  end

  @doc """
  The report as the text `mix ash_quick.check` prints, with the findings
  grouped by check.

      iex> AshQuick.Check.format(%AshQuick.Check.Report{})
      "No findings."
  """
  @spec format(Report.t()) :: String.t()
  def format(%Report{} = report) do
    [
      report.findings |> Enum.group_by(& &1.check) |> Enum.sort() |> Enum.map(&format_check/1),
      format_skipped(report.skipped),
      summary(report)
    ]
    |> List.flatten()
    |> Enum.join("\n")
  end

  defp format_check({check, findings}) do
    [
      "## #{check} (#{length(findings)})#{advisory_note(findings)}\n",
      Enum.map(findings, &(indent(&1.message) <> "\n"))
    ]
  end

  defp advisory_note([%Finding{severity: :advisory} | _]), do: " — advisory, not counted"
  defp advisory_note(_findings), do: ""

  defp format_skipped([]), do: []

  defp format_skipped(skipped) do
    ["## not checked\n", Enum.map(skipped, fn {_group, reason} -> indent(reason) <> "\n" end)]
  end

  defp summary(%Report{findings: []}), do: "No findings."

  defp summary(%Report{findings: findings}) do
    case length(findings) - length(defects(findings)) do
      0 -> "#{length(findings)} defect(s)."
      advisory -> "#{length(findings) - advisory} defect(s), #{advisory} advisory."
    end
  end

  defp indent(message) do
    message
    |> String.trim_trailing()
    |> String.split("\n")
    |> Enum.map_join("\n", fn
      "" -> ""
      line -> "  " <> line
    end)
  end

  defp domains(opts) do
    cond do
      domains = opts[:domains] -> domains
      otp_app = opts[:otp_app] -> Ash.Info.domains(otp_app)
      true -> []
    end
  end

  defp exempt(%Report{} = report, exemptions) do
    %{report | findings: Enum.reject(report.findings, &exempt?(&1, exemptions))}
  end

  defp exempt?(%Finding{check: check, subject: subject}, exemptions) do
    subject in Keyword.get(exemptions, check, [])
  end

  @doc """
  The findings `--strict` fails on: every finding that is not advisory.

      iex> AshQuick.Check.defects(%AshQuick.Check.Report{})
      []
  """
  @spec defects(Report.t() | [Finding.t()]) :: [Finding.t()]
  def defects(%Report{findings: findings}), do: defects(findings)

  def defects(findings) when is_list(findings),
    do: Enum.filter(findings, &(&1.severity != :advisory))
end
