import Config

# Ash requires this setting. `:codepoints` is how a SQL data layer counts
# `min_length` and `max_length`. It is set here so this project's own resources
# compile. A host sets its own.
config :ash, default_string_length_count: :codepoints

# The types this library ships, registered under the short names a host would
# spell in an attribute: `attribute :photo, :attachment`.
config :ash, :custom_types,
  attachment: AshQuick.AshTypes.Attachment,
  text: AshQuick.AshTypes.Text

config :ash, known_types: [AshQuick.AshTypes.Attachment, AshQuick.AshTypes.Text]

import_config "#{config_env()}.exs"
