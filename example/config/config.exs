# General application configuration, loaded before any dependency.
import Config

config :ash,
  default_page_type: :keyset,
  default_string_length_count: :codepoints,
  policies: [no_filter_static_forbidden_reads?: false],
  known_types: [AshQuick.AshTypes.Attachment, AshQuick.AshTypes.Text]

# The types AshQuick ships, registered under the short names a resource spells
# in an attribute: `attribute :photo, :attachment`.
config :ash, :custom_types,
  money: AshMoney.Types.Money,
  attachment: AshQuick.AshTypes.Attachment,
  text: AshQuick.AshTypes.Text

# `:ash_quick` comes after `:policies` and before `:pub_sub`, because the
# extension writes the `pub_sub` block itself. A section Spark does not name
# sorts last, which would put a hand-written block in the wrong place.
config :spark,
  formatter: [
    remove_parens?: true,
    "Ash.Resource": [
      section_order: [
        :postgres,
        :resource,
        :code_interface,
        :actions,
        :policies,
        :ash_quick,
        :pub_sub,
        :preparations,
        :changes,
        :validations,
        :multitenancy,
        :attributes,
        :relationships,
        :calculations,
        :aggregates,
        :identities
      ]
    ],
    "Ash.Domain": [section_order: [:resources, :policies, :authorization, :domain, :execution]]
  ]

config :example,
  ecto_repos: [Example.Repo],
  ash_domains: [Example.Accounts, Example.Catalog, Example.Uploads]

config :example, ExampleWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: ExampleWeb.ErrorHTML, json: ExampleWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Example.PubSub,
  live_view: [signing_salt: "aQ1vT7nP"]

# What AshQuick needs from the application. `:endpoint` and `:actor_resource`
# are read with `Application.compile_env/2`, so they are set here and not in a
# runtime config file.
config :ash_quick,
  endpoint: ExampleWeb.Endpoint,
  actor_resource: Example.Accounts.User,
  audit_resource: Example.Accounts.AuditLog,
  saved_filter_resource: Example.Accounts.SavedFilter,
  nav: ExampleWeb.Nav,
  storage: Example.Uploads.ObjectStore,
  error_translator: {ExampleWeb.CoreComponents, :translate_error},
  gettext: ExampleWeb.Gettext,
  timezone: "Etc/UTC",
  # Readers are anywhere: pages use the zone the browser reports, and a form
  # offers every zone. An application with readers in one zone leaves this out.
  timezones: :all

# `Example.Uploads.ObjectStore` signs through `AshQuick.Storage.S3` but names
# its own bucket, so these are only the library's fallback. The name is
# unrelated to the store's bucket on purpose, so a URL built from the wrong one
# is easy to see.
config :ash_quick,
  s3_bucket: "ash-quick-library-default",
  s3_host: "s3.invalid"

# Nothing here reaches a bucket: the presigned URL is the whole artifact, and
# ExAws refuses to sign without credentials.
config :ex_aws,
  access_key_id: "example-key",
  secret_access_key: "example-secret",
  region: "us-east-1"

# Pages show timestamps in the zone the reader's browser reports, and only a
# full time zone database can shift into one.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# No currency is converted here either, so the service would only call the
# network.
config :ex_money, auto_start_exchange_rate_service: false

# The locales of the pages, so dates and money read in Arabic for an Arabic
# reader. Localize ships only English data. `mix localize.download_locales` (in
# `mix setup` and in CI) fetches the rest into priv/localize, which is not
# committed. It reads only this file, so the list is written out here.
config :localize, otp_app: :example, supported_locales: [:en, :ar]

# `ash_quick` is a path dependency here, so it is not under deps/ where a
# host's NODE_PATH finds it: the alias points the import at the checkout.
config :esbuild,
  version: "0.28.2",
  example: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=. --alias:ash_quick=../..),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

config :tailwind,
  version: "4.3.5",
  example: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

config :phoenix, :json_library, Jason

import_config "#{config_env()}.exs"
