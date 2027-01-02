defmodule AshQuick.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/emadshaaban92/ash_quick"

  def project do
    [
      app: :ash_quick,
      version: @version,
      elixir: "~> 1.19",
      elixirc_paths: elixirc_paths(Mix.env()),
      # Writes the manifest of the colocated hooks, so a host's bundle can
      # import them (`assets/js/index.js` does, as `phoenix-colocated/ash_quick`).
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      start_permanent: Mix.env() == :prod,
      # The suite defines Ash resources at compile time, and each one carries
      # its own `Inspect` implementation. Consolidated protocols would make
      # those runtime implementations warn, so leave them unconsolidated in
      # :test. See the `Protocol` module docs.
      consolidate_protocols: Mix.env() != :test,
      deps: deps(),
      name: "AshQuick",
      description: "Declarative CRUD LiveViews for Ash resources",
      package: package(),
      docs: docs(),
      source_url: @source_url,
      # A translator wants to know which file a string lives in; nobody wants a
      # catalogue that churns every time a line is inserted above one.
      gettext: [write_reference_line_numbers: false]
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # Required. The resource layer, its DSL toolkit, and the web layer every
      # QuickView renders through.
      #
      # Floors track the versions the suite runs against. Two are also hard
      # minimums, so keep them if a floor is ever loosened: ash 3.35.0, where
      # `Ash.can_see_fields/4` (which decides the columns a field policy
      # hides) loads a policy authorizer itself instead of skipping one that
      # is not loaded yet, and ash_phoenix 2.3.27, which renames the
      # sub-forms under a row it moves (nested forms post under the wrong
      # names without it). That release also fixed CVE-2026-149224
      # (`AshPhoenix.FilterForm` filtered by a field a field policy hides),
      # and 2.3.25 fixed CVE-2026-82724..82727. ash
      # sits at 3.43.3 because before it a streamed bulk destroy, which is how
      # a list's bulk actions run, skipped a validation that has only
      # `atomic/3`. Earlier floors it covers: 3.43.0 fixed CVE-2026-133554 (a
      # `forbid_if` or `authorize_unless` check on `^actor` let a request
      # with no actor through), CVE-2026-140865 and CVE-2026-155842 (bulk
      # actions and an atomic `Ash.update_many/4` returned fields that field
      # policies hide), CVE-2026-154312 (so did records returned as structs),
      # CVE-2026-147603 (a keyset held the value of a sorted field that a
      # field policy hides) and CVE-2026-147785 (`at_path` in filter input
      # reached an embed's private attributes), 3.42.1 fixed
      # CVE-2026-141257 (`authorize?: nil` turned authorization off) and
      # CVE-2026-137151 (a bulk update or destroy of a query built for a read
      # action did not resolve `authorize?`), 3.42.0 fixed CVE-2026-137158 (an
      # atomic bulk destroy and a lateral-join load skipped read policies that
      # need a runtime check), CVE-2026-149518 (a filter check decided against
      # records evaluated calculations without the actor) and
      # CVE-2026-149755 (an `authorize? true` calculation loaded data without
      # authorization), 3.41.0 fixed
      # CVE-2026-140442 (`Ash.update_many/4` matched a target given by
      # primary key without the read policies), CVE-2026-137156
      # (`Ash.update_many/4` ignored the domain's `authorize?` default),
      # CVE-2026-146940 (a forbidden read ran its `around_transaction`
      # hooks), CVE-2026-146747 (a runtime check did not see attributes that
      # are not selected by default) and CVE-2026-146411 (a runtime filter
      # check was decided outside the action's tenant and `as_of`), 3.40.1 fixed
      # CVE-2026-118894 (an `authorize? true` calculation read relationships
      # loaded through an embedded or struct value without authorization),
      # 3.40.0 fixed CVE-2026-141127 (an atomic bulk update that fell back to
      # a stream skipped the read policies), 3.39.2 fixed CVE-2026-137446 (a
      # generic action ran its transaction hooks before it was authorized)
      # and the `on_lookup` update action that 3.39.1 broke, which AshPhoenix
      # forms with `on_lookup: :relate` read, 3.39.1 fixed CVE-2026-140867
      # (aggregates skipped the read policies of the records they read),
      # 3.39.0 fixed CVE-2026-126333 (`forbid_if` and `authorize_unless` let
      # through the records a runtime check should forbid), CVE-2026-135701
      # (a runtime check decided on attributes a read did not select, or on
      # an update or destroy) and CVE-2026-137159 (an atomic bulk update or
      # destroy skipped the read policies of related records in its filter),
      # 3.38.1 fixed CVE-2026-120299 (client input cast to an
      # `Ash.Type.Keyword` reached its fields' storage casting, as if it were
      # trusted), 3.38.0 fixed CVE-2026-124283 (a forged keyset cursor was
      # decoded as Erlang terms), 3.37.1 fixed EEF-CVE-2026-114214, 3.37.3
      # stopped an update that manages a relationship failing on a record
      # whose embed a field policy hides, and 3.37.4 asks a related field's
      # policies in a filter with `accessing_from`, as the filter form does.
      # phoenix_live_view sits at 1.2.17 because that release fixed
      # CVE-2026-147458 (a join that swapped the session and static tokens
      # skipped its live_session's on_mount hooks), CVE-2026-144882 (a
      # client-sent `sticky` flag kept a LiveView running after navigation)
      # and CVE-2026-134907 (many upload entries cost quadratic time), 1.2.16
      # fixed CVE-2026-144442 (`dynamic_tag/1` let a tag name inject
      # attributes), and 1.2.14 fixed CVE-2026-126334 (a LiveView joined
      # without a url skipped its live_session's on_mount hooks, where
      # AshQuick and the host check access). phoenix sits at 1.8.18 because
      # that release fixed CVE-2026-121807 (decoding a socket message could
      # use too much memory), and 1.8.17 fixed CVE-2026-129344 (an
      # unserializable channel message took down a shared topic) and
      # CVE-2026-128361 (an unsanitized presence key crashed the Presence
      # tracker AshQuick's browser sessions use).
      {:ash, "~> 3.43 and >= 3.43.3"},
      {:ash_phoenix, "~> 2.3 and >= 2.3.27"},
      {:spark, "~> 2.7"},
      {:phoenix, "~> 1.8 and >= 1.8.18"},
      {:phoenix_live_view, "~> 1.2 and >= 1.2.17"},
      {:phoenix_html, "~> 4.4"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.4"},
      {:nimble_options, "~> 1.2"},
      # The events `AshQuick.Telemetry` lists. Ash and Phoenix require it
      # already; named here because AshQuick calls it itself.
      {:telemetry, "~> 1.4"},

      # Where an error a page could not explain is reported. Required rather
      # than optional so that report has one destination, which
      # `mix ash_quick.check` can hold a host to configuring.
      {:tower, "~> 0.8"},

      # The temporary file an export is written through. Required: it is
      # small and has no dependencies of its own, and the export formats are
      # what the optional `exceed` and `nimble_csv` below turn on.
      {:briefly, "~> 0.5"},

      # Optional. Each one turns a feature on; without it the feature is absent
      # rather than broken — see `AshQuick.Config.exports_enabled?/0` and
      # `print_enabled?/0`, and `AshQuick.Storage.S3`.
      #
      # Optional deps are still fetched for this project itself, so the suite
      # exercises the features rather than only the guards.
      # 1.3.1 fixed CVE-2026-143855: a row with many quoted fields took
      # quadratic time to parse.
      {:nimble_csv, "~> 1.3 and >= 1.3.1", optional: true},
      {:exceed, "~> 0.7", optional: true},
      # 1.18.0 fixed EEF-CVE-2026-142369: `ChromicPDF.Plug` decoded the
      # cookie before checking its signature, so a forged cookie ran code.
      {:chromic_pdf, "~> 1.18", optional: true},
      {:ex_aws, "~> 2.8", optional: true},
      {:ex_aws_s3, "~> 2.6", optional: true},
      {:ex_money, "~> 6.3", optional: true},
      {:localize, "~> 1.6", optional: true},
      {:merge_pdf, "~> 0.5", optional: true},

      # The installer and generators are mix tasks in this package, and a host
      # runs them in its own environment — so `only: [:dev, :test]` would leave
      # them uncompilable exactly where they are used. Optional, so a project
      # that never generates anything does not carry them.
      {:igniter, "~> 0.8", optional: true},
      {:sourceror, "~> 1.13", optional: true},

      # Tooling.
      {:lazy_html, ">= 0.0.0", only: :test},
      # A full time zone database, so the suite shows timestamps in a reader's
      # zone; Elixir's own knows UTC alone.
      {:tz, "~> 0.28", only: :test},
      {:simple_sat, "~> 0.1", only: [:test]},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.19", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      # Spelled out, because four of these are not in Hex's default set and
      # each is load-bearing: `assets` is the client half a host imports into
      # its `app.js`, `package.json` is what lets it import that as
      # `ash_quick`, and `usage-rules.md` / `usage-rules` are what
      # `mix usage_rules.sync` delivers to a consuming project's agents.
      files: [
        "lib",
        "priv",
        "assets",
        "usage-rules.md",
        "usage-rules",
        ".formatter.exs",
        "mix.exs",
        "package.json",
        "README.md",
        "guides",
        "CHANGELOG.md",
        "LICENSE"
      ]
    ]
  end

  defp docs do
    [
      main: "readme",
      # The changelog names functions and modules as they were when each entry
      # was written, so a later rename or removal must not fail the docs build.
      skip_undefined_reference_warnings_on: ["CHANGELOG.md"],
      extras: [
        "README.md",
        "guides/installation.md",
        "guides/resources.md",
        "guides/versioning-and-audit.md",
        "guides/lists.md",
        "guides/forms.md",
        "guides/authorization.md",
        "guides/localization.md",
        "guides/storage.md",
        "guides/production.md",
        "guides/testing.md",
        "usage-rules.md",
        "CHANGELOG.md"
      ],
      groups_for_extras: [
        "Getting started": ["guides/installation.md", "guides/resources.md"],
        Guides: [
          "guides/versioning-and-audit.md",
          "guides/lists.md",
          "guides/forms.md",
          "guides/authorization.md",
          "guides/localization.md",
          "guides/storage.md",
          "guides/production.md",
          "guides/testing.md"
        ],
        About: ["usage-rules.md", "CHANGELOG.md"]
      ],
      groups_for_modules: [
        "Resource extension": [
          AshQuick,
          AshQuick.Info,
          AshQuick.Labels,
          AshQuick.Topics,
          AshQuick.PubSub.Notice,
          AshQuick.ReadOnlyFields.Info,
          AshQuick.AshTypes.Attachment,
          AshQuick.AshTypes.Attachment.Value,
          AshQuick.AshTypes.Text
        ],
        Pages: [
          AshQuick.LiveView.QuickView,
          AshQuick.LiveView.Router,
          AshQuick.LiveView.Mount,
          AshQuick.LiveView.RouteGate,
          AshQuick.LiveView.RouteGate.NotAllowedError,
          AshQuick.LiveView.QuickField,
          AshQuick.LiveView.Neighbours,
          AshQuick.LiveView.EnumOptions,
          AshQuick.LiveView.FieldErrors,
          AshQuick.LiveView.StoredMap,
          AshQuick.LiveView.DownloadUtils,
          AshQuick.LiveView.PrintUtils,
          AshQuick.FormState,
          AshQuick.FormState.Field,
          AshQuick.Components,
          AshQuick.LiveView.Components.FilterForm,
          AshQuick.FilterText,
          AshQuick.SavedFilter.Store,
          AshQuick.LiveView.Components.Sidebar,
          AshQuick.LiveView.Components.NavGrid,
          AshQuick.LiveView.Components.ImpersonationBanner
        ],
        "Host seams": [
          AshQuick.Scope,
          AshQuick.Scope.Provenance,
          AshQuick.AccessControl,
          AshQuick.Nav,
          AshQuick.Nav.Info,
          AshQuick.Nav.Entry,
          AshQuick.Nav.Group,
          AshQuick.Nav.Section,
          AshQuick.FormInput,
          AshQuick.FormInput.Money,
          AshQuick.PrintTemplate,
          AshQuick.ReadOnlyFields.Check,
          AshQuick.ReadOnlyFields.Check.Context
        ],
        Audit: [
          AshQuick.Audit.Change,
          AshQuick.Audit.Preparation,
          AshQuick.Audit.Store,
          AshQuick.Audit.ActorError,
          AshQuick.Audit.WriteError
        ],
        Storage: [
          AshQuick.Storage,
          AshQuick.Storage.S3,
          AshQuick.Storage.S3.Proxy,
          AshQuick.Storage.S3.Proxy.Plug,
          AshQuick.Storage.Local,
          AshQuick.Storage.Local.Plug,
          AshQuick.Storage.Sweeper
        ],
        Printing: [AshQuick.Print, AshQuick.PdfRenderer, AshQuick.PdfRenderer.ChromicPDF],
        Impersonation: [
          AshQuick.Impersonation,
          AshQuick.Impersonation.NoOp,
          AshQuick.Impersonation.NotAllowedError,
          AshQuick.Impersonation.Revocations,
          AshQuick.Impersonation.Token,
          AshQuick.LiveView.Impersonation,
          AshQuick.LiveView.BrowserSessionsLive,
          AshQuick.BrowserSession,
          AshQuick.BrowserSessionPresence
        ],
        "Configuration and runtime": [
          AshQuick.Config,
          AshQuick.Supervisor,
          AshQuick.Telemetry,
          AshQuick.Check,
          AshQuick.Check.Finding,
          AshQuick.Check.Report,
          AshQuick.Gettext,
          AshQuick.Locale,
          AshQuick.Timezones,
          AshQuick.ClientIp
        ]
      ]
    ]
  end
end
