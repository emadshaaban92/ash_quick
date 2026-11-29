defmodule AshQuick.CheckTest do
  @moduledoc """
  The compliance check against a fixture application built to fail every one of
  its checks at once.

  Asserted as the whole set rather than one test per check, because the set is
  the claim: a check that silently stops firing is the failure this task exists
  to prevent, and only comparing the lot catches one going missing.
  """
  use ExUnit.Case, async: true

  alias AshQuick.Check
  alias AshQuick.Check.Report
  alias AshQuick.Test.Check.AccessControl
  alias AshQuick.Test.Check.Domain
  alias AshQuick.Test.Check.HostGate
  alias AshQuick.Test.Check.Nav

  doctest AshQuick.Check

  # Tower's reporters are passed in rather than read, so this module never
  # touches the `:tower` app env; `AshQuick.CheckTowerConfigTest` reads it.
  defp run(opts \\ []) do
    Check.run(
      Keyword.merge(
        [
          domains: [Domain],
          nav: Nav,
          actor_resource: AshQuick.Test.Check.Twin,
          exempt: [],
          gates: [{HostGate, :require_user}, HostGate],
          tower_reporters: [Tower.EphemeralReporter]
        ],
        opts
      )
    )
  end

  defp found(%Report{findings: findings}), do: Enum.map(findings, &{&1.check, &1.subject})

  defp only_tower(%Report{findings: findings}),
    do: Enum.filter(findings, &(&1.check == :unconfigured_error_reporter))

  describe "what the check finds" do
    test "every check fires, and names what it is about" do
      assert found(run()) == [
               {:missing_extension, AshQuick.Test.Check.Bare},
               {:colliding_liveness_prefix, "signal"},
               {:hand_routed_quick_view, "/hand_routed"},
               {:mislabelled_route, "/plain"},
               {:stray_base_path, "/elsewhere"},
               {:unroutable_action, "/widgets/:id/rename"},
               {:unroutable_action, "/widgets/:id/destroy"},
               {:unroutable_show, "/gizmos/:id"},
               {:ungated_quick_view, "/gizmos"},
               {:ungated_quick_view, "/my_twins"},
               {:unrouted_display_path, AshQuick.Test.Check.Gizmo},
               {:ambiguous_display_path, AshQuick.Test.Check.Twin},
               {:unrouted_display_path, AshQuick.Test.Check.Stray},
               {:unrouted_nav_path, "/missing"},
               {:unrouted_grant, "/gone"},
               {:linkless_route, "/orphan"},
               {:unreachable_entry, "/missing"},
               {:unreachable_entry, "/gizmos"},
               {:unconfigured_error_reporter, :tower}
             ]
    end

    # The three that were dropped for asking a resource to justify a decision it
    # had already stated, or to hold a convention the library argues against.
    test "no check reports a stated opt-out or a missing lookup action" do
      checks = run() |> found() |> Keyword.keys() |> Enum.uniq()

      refute :unversioned in checks
      refute :unaudited in checks
      refute :unsearchable in checks
      refute :tileless_route in checks
    end

    # A resource that publishes nothing collides with nothing, so the check has
    # to turn on `enabled?` rather than on the prefix alone.
    test "a prefix collision names every resource sharing the topic" do
      assert [collision] =
               run().findings |> Enum.filter(&(&1.check == :colliding_liveness_prefix))

      assert collision.message =~ "AshQuick.Test.Check.Echo"
      assert collision.message =~ "AshQuick.Test.Check.Repeat"
      refute collision.message =~ "AshQuick.Test.Check.Widget"
    end

    # An unadopted resource and an unlinked record are the only advisories, and
    # `--strict` reads `defects/1` rather than the whole list.
    test "advisories do not fail a strict run" do
      report = run()

      assert [
               %{check: :missing_extension, severity: :advisory},
               %{check: :ambiguous_display_path, severity: :advisory}
             ] = Enum.filter(report.findings, &(&1.severity == :advisory))

      defects = Enum.map(Check.defects(report), &{&1.check, &1.subject})

      refute {:missing_extension, AshQuick.Test.Check.Bare} in defects
      refute {:ambiguous_display_path, AshQuick.Test.Check.Twin} in defects
    end

    # A declared path is the resource's word, so it is held to the router even
    # where the router would have derived none.
    test "a declared display path that is not the resource's details page is a defect" do
      assert [unserved, elsewhere] =
               Enum.filter(run().findings, &(&1.check == :unrouted_display_path))

      assert %{subject: AshQuick.Test.Check.Gizmo, severity: :defect} = unserved
      assert unserved.message =~ "/gizmos/<id> is answered by nothing"

      assert %{subject: AshQuick.Test.Check.Stray, severity: :defect} = elsewhere
      assert elsewhere.message =~ "/widgets/<id> is AshQuick.Test.Check.Widget's page"
    end

    # Only a writer is linked, so a resource nothing links is not asked to
    # choose between its pages.
    test "two pages over a resource that is not the actor resource are not reported" do
      checks = run(actor_resource: AshQuick.Test.Check.Widget) |> found() |> Keyword.keys()

      refute :ambiguous_display_path in checks
    end

    # A dead grant has no entry either. Reporting both would bury the one fact
    # that explains them.
    test "a grant the router does not serve is reported once, as itself" do
      for {check, subject} <- found(run()), subject == "/gone" do
        assert check == :unrouted_grant
      end
    end

    # `/twins` is gated with options and `/widgets` shares its base path with a
    # hand-written route in the same session, so neither is reported.
    test "an ungated QuickView names where it is routed" do
      assert [outside, ungated] =
               Enum.filter(run().findings, &(&1.check == :ungated_quick_view))

      assert outside.message =~
               "/gizmos serves AshQuick.Test.Check.GizmoLive.Quick outside any live session"

      assert ungated.message =~ "in the live session :ungated, which does not run"
    end

    # A host's own gate is known to the check only by the stage it is named as,
    # so one unnamed, or named with another argument, gates nothing.
    test "a host's own gate counts once it is named, as on_mount names it" do
      ungated = fn opts ->
        for %{check: :ungated_quick_view, subject: subject} <- run(opts).findings, do: subject
      end

      assert ungated.(gates: []) == ~w(/gizmos /host_gated /host_gated_bare /my_twins)

      assert ungated.(gates: [{HostGate, :other}]) ==
               ~w(/gizmos /host_gated /host_gated_bare /my_twins)

      assert ungated.(gates: [HostGate]) == ~w(/gizmos /host_gated /my_twins)
      assert ungated.(gates: [{HostGate, :default}]) == ~w(/gizmos /host_gated /my_twins)

      assert ungated.(gates: [{HostGate, :require_user}]) ==
               ~w(/gizmos /host_gated_bare /my_twins)
    end

    test "an ungated QuickView is told how to name a gate of its own" do
      [finding | _] = for %{check: :ungated_quick_view} = f <- run().findings, do: f

      assert finding.message =~ "check: [gates: [{MyAppWeb.UserAuth, :require_user}]]"
    end

    test "nothing is found when there is nothing to check" do
      assert %Report{findings: []} =
               Check.run(domains: [], nav: nil, exempt: [], tower_reporters: [])
    end
  end

  describe "where unexplained errors are reported" do
    # The default delivers nowhere, so the errors a page reduced to a generic
    # sentence are lost — broken, not unfinished, so it counts under --strict.
    test "Tower's default reporter is a defect" do
      assert [finding] = only_tower(run(tower_reporters: [Tower.EphemeralReporter]))

      assert %{subject: :tower, severity: :defect} = finding
      assert finding.message =~ "config :tower, reporters: ["
      assert finding in Check.defects(run())
    end

    # Nobody writes an empty list by accident; hosts set it in test.
    test "an explicit empty list is a decision, not reported" do
      assert only_tower(run(tower_reporters: [])) == []
    end

    test "any other list is not reported" do
      assert only_tower(run(tower_reporters: [SomeReporter])) == []
      assert only_tower(run(tower_reporters: [Tower.EphemeralReporter, SomeReporter])) == []
    end

    test "is exempted under :tower" do
      assert only_tower(run(exempt: [unconfigured_error_reporter: [:tower]])) == []
    end
  end

  describe "exemptions" do
    test "drop a finding matched on both its check and its subject" do
      found = found(run(exempt: [linkless_route: ["/orphan"], unrouted_grant: ["/gone"]]))

      refute {:linkless_route, "/orphan"} in found
      refute {:unrouted_grant, "/gone"} in found

      # And only those: another subject under the same check still reports.
      assert {:unreachable_entry, "/missing"} in found
    end

    test "naming a subject under the wrong check exempts nothing" do
      assert {:linkless_route, "/orphan"} in found(run(exempt: [unroutable_show: ["/orphan"]]))
    end
  end

  describe "what did not run is reported rather than passing" do
    # The router is the nav's, so losing the nav loses the routing checks too —
    # and both say so rather than one standing in for the other.
    test "a nav that is not configured, and the router that came with it" do
      assert %Report{skipped: skipped} = run(nav: nil)

      assert {:routing, routing} = List.keyfind(skipped, :routing, 0)
      assert routing =~ "no router was given"

      assert {:nav, nav} = List.keyfind(skipped, :nav, 0)
      assert nav =~ "no nav is configured"
    end

    test "an access control that cannot enumerate what it grants" do
      report = run(access_control: AshQuick.Test.Check.SilentAccessControl)

      assert [{:nav, reason}] = report.skipped
      assert reason =~ "exports no `all_routes/0`"

      # The checks that do not depend on a role still run.
      assert {:unrouted_nav_path, "/missing"} in found(report)
      refute {:linkless_route, "/orphan"} in found(report)
    end

    test "no domains to read resources from" do
      report = run(domains: [])

      assert {:resources, reason} = List.keyfind(report.skipped, :resources, 0)
      assert reason =~ "no domains"
      assert found(report) |> Keyword.keys() |> Enum.uniq() == ~w(
               hand_routed_quick_view mislabelled_route stray_base_path unroutable_action
               unroutable_show ungated_quick_view unrouted_nav_path unrouted_grant linkless_route unreachable_entry
               unconfigured_error_reporter
             )a
    end

    test "an access control the nav declares is used when it can enumerate" do
      assert %Report{skipped: []} = run(access_control: AccessControl)
    end
  end

  describe "format/1" do
    test "groups by check, in a stable order, and carries each message whole" do
      text = run() |> Check.format()

      assert text =~ "## missing_extension (1) — advisory, not counted"
      assert text =~ "## unreachable_entry (2)"
      assert text =~ "AshQuick.Test.Check.Bare does not carry the AshQuick extension."
      assert text =~ "17 defect(s), 2 advisory."

      checks = Regex.scan(~r/^## (\w+)/m, text, capture: :all_but_first) |> List.flatten()
      assert checks == Enum.sort(checks)
    end

    test "says what did not run, beside what did" do
      text = run(nav: nil) |> Check.format()

      assert text =~ "## not checked"
      assert text =~ "no nav is configured"
    end

    test "says so plainly when there is nothing to report" do
      assert Check.format(%Report{}) =~ "No findings."
    end
  end
end

defmodule AshQuick.CheckLocalStorageTest do
  # `AshQuick.Storage.Local` reads its `:at` from configuration, so the case
  # runs alone while it swaps it.
  use ExUnit.Case, async: false

  alias AshQuick.Check.Storage
  alias AshQuick.Storage.Local

  defmodule ForwardingRouter do
    use Phoenix.Router

    scope "/admin" do
      forward "/files", AshQuick.Storage.Local.Plug
    end
  end

  defmodule BareRouter do
    use Phoenix.Router
  end

  defmodule PipedRouter do
    use Phoenix.Router

    pipeline :browser do
      plug :accepts, ["html"]
    end

    scope "/admin" do
      pipe_through :browser
      forward "/files", AshQuick.Storage.Local.Plug
    end
  end

  defmodule WrappedStore do
    use AshQuick.Storage.Local
  end

  setup do
    previous = Application.get_env(:ash_quick, Local)
    Application.put_env(:ash_quick, Local, at: "/admin/files")

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ash_quick, Local, previous),
        else: Application.delete_env(:ash_quick, Local)
    end)
  end

  test "a router forwarding the storage's path to its plug is not reported" do
    assert Storage.run(ForwardingRouter, Local) == {[], []}
  end

  test "a router forwarding nothing there is a defect naming the forward to add" do
    assert {[finding], []} = Storage.run(BareRouter, Local)

    assert %{check: :unserved_storage, subject: "/admin/files", severity: :defect} =
             finding

    assert finding.message =~ ~s(forward "/admin/files", AshQuick.Storage.Local.Plug)
  end

  test "a forward at another path is reported" do
    Application.put_env(:ash_quick, Local, at: "/files")
    assert {[%{subject: "/files"}], []} = Storage.run(ForwardingRouter, Local)
  end

  test "a forward inside a pipeline is a defect" do
    assert {[finding], []} = Storage.run(PipedRouter, Local)
    assert %{check: :piped_storage, subject: "/admin/files"} = finding
    assert finding.message =~ "[:browser]"
  end

  test "a storage module that uses Local is held to the forward too" do
    assert {[%{check: :unserved_storage}], []} = Storage.run(BareRouter, WrappedStore)
    assert Storage.run(ForwardingRouter, WrappedStore) == {[], []}
  end

  test "another storage module is not asked about" do
    assert Storage.run(BareRouter, AshQuick.Storage.S3) == {[], []}
  end
end

defmodule AshQuick.CheckS3ProxyStorageTest do
  # `AshQuick.Storage.S3.Proxy` reads its `:at` from configuration, so the case
  # runs alone while it swaps it.
  use ExUnit.Case, async: false

  alias AshQuick.Check.Storage
  alias AshQuick.Storage.S3.Proxy

  defmodule ForwardingRouter do
    use Phoenix.Router

    scope "/admin" do
      forward "/files", AshQuick.Storage.S3.Proxy.Plug
    end
  end

  defmodule LocalRouter do
    use Phoenix.Router

    scope "/admin" do
      forward "/files", AshQuick.Storage.Local.Plug
    end
  end

  defmodule PipedRouter do
    use Phoenix.Router

    pipeline :browser do
      plug :accepts, ["html"]
    end

    scope "/admin" do
      pipe_through :browser
      forward "/files", AshQuick.Storage.S3.Proxy.Plug
    end
  end

  defmodule WrappedStore do
    use AshQuick.Storage.S3.Proxy
  end

  setup do
    previous = Application.get_env(:ash_quick, Proxy)
    Application.put_env(:ash_quick, Proxy, at: "/admin/files")

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ash_quick, Proxy, previous),
        else: Application.delete_env(:ash_quick, Proxy)
    end)
  end

  test "a router forwarding the storage's path to its plug is not reported" do
    assert Storage.run(ForwardingRouter, Proxy) == {[], []}
    assert Storage.run(ForwardingRouter, WrappedStore) == {[], []}
  end

  test "a forward to the local plug is a defect naming the proxy's plug" do
    assert {[finding], []} = Storage.run(LocalRouter, Proxy)
    assert %{check: :unserved_storage, subject: "/admin/files"} = finding
    assert finding.message =~ ~s(forward "/admin/files", AshQuick.Storage.S3.Proxy.Plug)
    assert finding.message =~ "config :ash_quick, AshQuick.Storage.S3.Proxy"
  end

  test "a forward inside a pipeline is a defect" do
    assert {[%{check: :piped_storage}], []} = Storage.run(PipedRouter, WrappedStore)
  end

  test "with no router, says the forward was not read" do
    assert {[], [{:storage, reason}]} = Storage.run(nil, Proxy)
    assert reason =~ "AshQuick.Storage.S3.Proxy"
  end
end
