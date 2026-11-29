import Config

# The suite's stand-ins for the modules a host supplies, and the bucket the
# default `AshQuick.Storage.S3` builds URLs for. `:actor_resource` and
# `:endpoint` are read with `compile_env`, so they are set here and not in a
# test's setup. See `AshQuick.Config`.
#
# `:gettext` is a backend over the Arabic seed, so the suite translates as a
# host does.
#
# `:storage` names a store with its own bucket, so the two buckets can be told
# apart: `AshQuick.Test.Uploads.ObjectStore` serves the host's, and `:s3_bucket`
# is only the fallback of `AshQuick.Storage.S3`.
config :ash_quick,
  actor_resource: AshQuick.Test.Actor,
  audit_resource: AshQuick.Test.AuditLog,
  storage: AshQuick.Test.Uploads.ObjectStore,
  gettext: AshQuick.Test.Gettext,
  s3_bucket: "ash-quick-test-bucket",
  s3_host: "s3.example.invalid"

# `AshQuick.Storage.S3` presigns through ExAws, which needs credentials. Nothing
# here reaches a bucket: only the URLs are asserted. Nothing converts a currency
# either, so the exchange rate service is off.
config :ex_money, auto_start_exchange_rate_service: false

config :ex_aws,
  access_key_id: "ash-quick-test-key",
  secret_access_key: "ash-quick-test-secret",
  region: "us-east-1"

# The ETS data layer logs every write at :debug. The suite writes on purpose,
# and that output would hide a real failure.
config :logger, level: :warning

# A reader's zone can be any IANA zone, which needs a full time zone database.
# The suite reads pages in several zones, so it allows them all.
# `AshQuick.TimezonesTest` sets the list it tests itself.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase
config :ash_quick, timezones: :all
