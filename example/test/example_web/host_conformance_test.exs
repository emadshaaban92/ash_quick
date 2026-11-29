defmodule ExampleWeb.HostConformanceTest do
  @moduledoc """
  The contracts AshQuick asks of the application around it, asserted rather than
  assumed.

  Each of these fails silently in production if it is wrong: a scope that
  satisfies neither protocol leaves audit rows with no real actor, a socket
  without `:peer_data` leaves every audited write with no address, and a
  storage module the config names but that implements nothing serves objects
  the host is still holding. The library provides the probe for each; this is
  where the application uses it.
  """
  use ExUnit.Case, async: true

  # A host gets these checks without writing them, and so does this app. An
  # empty `skipped` shows that every check really ran.
  test "the application diverges from none of AshQuick's conventions" do
    report = AshQuick.Check.run(otp_app: :example)

    assert report.skipped == []
    assert report.findings == [], AshQuick.Check.format(report)
  end

  test "the scope satisfies both halves of the provenance contract" do
    assert AshQuick.Scope.contract_violations(Example.Scope) == []
  end

  test "the endpoint's socket carries what the mount reads an address from" do
    assert AshQuick.LiveView.Mount.connect_info_violations(ExampleWeb.Endpoint) == []
  end

  test "the client IP source is one the mount can read" do
    assert AshQuick.ClientIp.config_violations() == []
  end

  test "the modules this application supplies by name are the ones it wired" do
    assert AshQuick.Config.actor_resource() == Example.Accounts.User
    assert AshQuick.Config.audit_resource() == Example.Accounts.AuditLog
    assert AshQuick.Config.nav() == ExampleWeb.Nav
    assert AshQuick.Config.endpoint() == ExampleWeb.Endpoint
  end

  test "the storage seam is this application's, not the library's default" do
    assert AshQuick.Config.storage() == Example.Uploads.ObjectStore

    # And the store is really used: the URL is built for the host's bucket,
    # which is not the one `AshQuick.Storage.S3` falls back to.
    refute Example.Uploads.ObjectStore.bucket() == AshQuick.Config.s3_bucket()

    value = %AshQuick.AshTypes.Attachment.Value{key: "public/products/x.jpg"}

    assert {:ok, url} = AshQuick.Storage.url_for(value)
    assert url =~ Example.Uploads.ObjectStore.bucket()
    refute url =~ AshQuick.Config.s3_bucket()
  end

  test "export is on, and print is on only through the test build's renderer" do
    # `chromic_pdf` is not a dependency on purpose (see `mix.exs`). The test
    # build's prints (`Example.Test.Printable`) compile because
    # `config/test.exs` names a renderer. `AshQuick.PrintVerifierTest` shows
    # they would not without one.
    assert AshQuick.Config.export_formats() == [:xlsx, :csv]
    refute Code.ensure_loaded?(ChromicPDF)
    assert AshQuick.Config.print_enabled?()
    assert AshQuick.Config.pdf_renderer() == Example.Test.PdfRendererDouble
  end
end
