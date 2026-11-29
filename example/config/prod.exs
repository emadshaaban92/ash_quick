import Config

# This app is a test host and a local demo. It is never deployed. The file
# exists so `MIX_ENV=prod mix compile` still finds a config.
config :example, ExampleWeb.Endpoint, cache_static_manifest: "priv/static/cache_manifest.json"

config :logger, level: :info
