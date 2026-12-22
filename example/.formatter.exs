[
  import_deps: [
    :ash_quick,
    :ash_phoenix,
    :ash_postgres,
    :ash,
    :ecto,
    :ecto_sql,
    :phoenix,
    :stream_data
  ],
  subdirectories: ["priv/*/migrations"],
  plugins: [Spark.Formatter, Phoenix.LiveView.HTMLFormatter],
  inputs: ["*.{heex,ex,exs}", "{config,lib,test}/**/*.{heex,ex,exs}", "priv/*/seeds.exs"]
]
