import Config

config :ash, policies: [show_policy_breakdowns?: true], disable_async?: true

config :example, Example.Repo,
  username: "admin",
  password: "admin",
  hostname: "db",
  database: "example_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :example, ExampleWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "Yb3sXqNvE8mR1tKzP5gWjA7cHdLuF2oZi6QeTyVnMxBrJ4kSaC0pDlUhGwIfOt9K",
  # Only a run that includes the browser tests serves it, which
  # `test/test_helper.exs` turns on.
  server: false

# A browser test's requests and LiveViews join its database transaction. See
# `ExampleWeb.SqlSandbox`.
config :example, sql_sandbox: true

config :logger, level: :warning

config :phoenix, :plug_init_mode, :runtime
config :phoenix, :sort_verified_routes_query_params, true

config :phoenix_live_view, enable_expensive_runtime_checks: true

config :phoenix_test, :endpoint, ExampleWeb.Endpoint

# The browser tests (`test/browser`, tagged `:playwright`) run Chromium through
# the Playwright that `assets/package.json` installs. One browser at a time,
# because the pages share ETS tables. Each assertion waits up to 5s.
# `PW_SCREENSHOT=true` keeps a screenshot of each test's last page under
# `screenshots/`, and `PW_TRACE=true` a Playwright trace under `traces/`.
# `PW_CHROMIUM` names a Chromium to use on a machine that cannot download one.
# A cold Chromium on a CI runner can take more than phoenix_test_playwright's
# default 4s to launch, and a launch that times out fails the whole first
# browser test module. The browser launches once per run, so a 30s limit costs
# nothing when the launch is quick.
config :phoenix_test,
  otp_app: :example,
  playwright:
    [
      browser_pools: [[id: :chromium, browser: :chromium, size: 1]],
      browser_pool: :chromium,
      browser_launch_timeout: to_timeout(second: 30),
      timeout: to_timeout(second: 5),
      trace: System.get_env("PW_TRACE", "false") in ~w(t true),
      screenshot: System.get_env("PW_SCREENSHOT", "false") in ~w(t true)
    ] ++ if(path = System.get_env("PW_CHROMIUM"), do: [executable_path: path], else: [])

# An export really uploads the file it generated. `Example.Test.S3Stub` is a
# bucket in ETS, so a test can read the bytes a reader would download.
config :ex_aws, :http_client, Example.Test.S3Stub

# Only the cases that swap `:storage` to `AshQuick.Storage.Local` write here;
# the router forwards `/test/files` to its plug.
config :ash_quick, AshQuick.Storage.Local,
  root: Path.join(System.tmp_dir!(), "ash_quick_example_local_storage"),
  endpoint: ExampleWeb.Endpoint,
  at: "/test/files"

# Only the tests that swap `:storage` to `AshQuick.Storage.S3.Proxy` use this
# bucket, through `Example.Test.S3Stub`. The router forwards
# `/test/proxied_files` to its plug.
config :ash_quick, AshQuick.Storage.S3.Proxy,
  bucket: "ash-quick-example-proxied",
  endpoint: ExampleWeb.Endpoint,
  at: "/test/proxied_files"

# `ExampleWeb.Router` serves pages over `test/support` resources only when
# this is set, the way `:dev_routes` gates the dashboard.
config :example, test_routes: true

# The pages `ExampleWeb.Router` serves over `test/support` resources. No role is
# granted them, so no nav shows them. Their live session runs no
# `AshQuick.LiveView.RouteGate`, because each test drives them as the actor it
# needs. The check reports both facts.
test_pages = [
  "/test/actor_rows",
  "/test/atomic_brands",
  "/test/brand_filter",
  "/test/brand_record_filter",
  "/test/bulk_guarded",
  "/test/bulk_inputs",
  "/test/bulk_named",
  "/test/checkbox_widths",
  "/test/counted_bins",
  "/test/counted_box_codes",
  "/test/counted_boxes",
  "/test/created_picks",
  "/test/dated_entries",
  "/test/default_pages",
  "/test/digits_only",
  "/test/downloadable",
  "/test/embed_pages",
  "/test/enum_picks",
  "/test/field_rows",
  "/test/filter_fields",
  "/test/filter_fields_cells",
  "/test/filter_fields_drawn_named",
  "/test/filter_fields_drawn_none",
  "/test/filter_fields_named",
  "/test/filter_fields_none",
  "/test/filter_fields_salary",
  "/test/form_inputs",
  "/test/form_stages",
  "/test/hidden_address",
  "/test/hidden_fields",
  "/test/labelled_loans",
  "/test/last_writes",
  "/test/live_rows",
  "/test/long_forms",
  "/test/managed_nest",
  "/test/keyed_rows",
  "/test/keyed_items",
  "/test/seat_rows",
  "/test/managed_rows",
  "/test/managed_rows_held",
  "/test/managed_rows_narrow",
  "/test/managed_rows_locked",
  "/test/managed_rows_hidden",
  "/test/lookup_items",
  "/test/named_rows",
  "/test/named_rows_counted",
  "/test/custom_details",
  "/test/order_forms",
  "/test/neighbour_queue",
  "/test/neighbour_rows",
  "/test/nested_items",
  "/test/offset_pages",
  "/test/opened_rows",
  "/test/opened_rows_primary",
  "/test/picked_labels",
  "/test/picked_rows",
  "/test/printable",
  "/test/record_filter",
  "/test/record_cell_filter",
  "/test/record_equals_filter",
  "/test/picked_places",
  "/test/private_create",
  "/test/quiet_writes",
  "/test/related_filter",
  "/test/related_filter_default",
  "/test/related_filter_defaults",
  "/test/required_attachments",
  "/test/required_entries",
  "/test/required_picks",
  "/test/saved_filters",
  "/test/saved_filters_narrow",
  "/test/second_lists",
  "/test/secrets",
  "/test/shadowed_arguments",
  "/test/shaped_bundles",
  "/test/shaped_orders",
  "/test/shelved_crates",
  "/test/small_pages",
  "/test/sorted_rows",
  "/test/sorted_rows_named",
  "/test/sourced_labels",
  "/test/stored_map_lists",
  "/test/two_file_rows",
  "/test/typed_inputs",
  "/test/uncounted_pages",
  "/test/union_marks",
  "/test/required_union_marks",
  "/test/tagged_union_marks",
  "/test/unseen_keepers",
  "/test/value_lists",
  "/test/vault_filter",
  "/test/wide_offset_pages",
  "/test/worded_policy",
  "/test/writers_only"
]

config :ash_quick,
  check: [
    exempt: [
      unreachable_entry: test_pages,
      ungated_quick_view: test_pages,
      # Tower keeps its default reporter on purpose: it holds events in memory,
      # and `Example.ActionErrorsTest` reads them back.
      unconfigured_error_reporter: [:tower],
      # A join no page renders, keyed by its pair of ids.
      missing_extension: [Example.Catalog.ProductLabel]
    ]
  ]

# A print comes back as the template's HTML behind a PDF header, read from the
# pushed event, so no Chrome is needed. Only the test build prints
# (`Example.Test.Printable`), so only it names a renderer. Without one
# `AshQuick.Print.Verifier` would refuse to compile a resource that prints.
config :ash_quick, pdf_renderer: Example.Test.PdfRendererDouble

# A host type drawn by its own input, as a scalar and as a list, and a `Money`
# NewType given the plain text input. See `Example.Test.FormInputs`.
config :ash_quick,
  form_inputs: %{
    Example.Test.FormInputs.Phone => Example.Test.FormInputs.PhoneInput,
    {:array, Example.Test.FormInputs.Phone} => Example.Test.FormInputs.PhonesInput,
    Example.Test.FormInputs.PlainPrice => false
  }
