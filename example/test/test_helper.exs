# `:s3_server` cases need an S3-compatible server; see `Example.S3ServerTest`.
# `:playwright` cases need Chromium and the Playwright `assets/package.json`
# installs; see `ExampleWeb.BrowserCase`.
ExUnit.start(exclude: [:s3_server, :playwright])

# Only a run that includes the browser tests serves the app over HTTP and starts
# the browser driver. So a plain `mix test` binds no port and needs no Node.js.
# The endpoint reads `:server` when it starts, so it is restarted.
if :playwright in Keyword.get(ExUnit.configuration(), :include, []) do
  endpoint = Application.fetch_env!(:example, ExampleWeb.Endpoint)
  Application.put_env(:example, ExampleWeb.Endpoint, Keyword.put(endpoint, :server, true))
  :ok = Supervisor.terminate_child(Example.Supervisor, ExampleWeb.Endpoint)
  {:ok, _pid} = Supervisor.restart_child(Example.Supervisor, ExampleWeb.Endpoint)

  {:ok, _pid} = PhoenixTest.Playwright.Supervisor.start_link()
  Application.put_env(:phoenix_test, :base_url, ExampleWeb.Endpoint.url())
end

Ecto.Adapters.SQL.Sandbox.mode(Example.Repo, :manual)

# Ash's Ets data layer registers a table's manager before the manager creates
# the table. Two async tests that touch it first at the same time can get
# `:table_not_found`. Creating each table up front avoids that.
for resource <- [
      Example.Test.BulkGuarded,
      Example.Test.CountedLabels.Bin,
      Example.Test.CountedLabels.Box,
      Example.Test.CountedLabels.Item,
      Example.Test.CountedLabels.Packing,
      Example.Test.DefaultPages,
      Example.Test.DigitsOnly,
      Example.Test.EmbedPages,
      Example.Test.EmbedPages.Tag,
      Example.Test.EmbedPages.Tagging,
      Example.Test.HiddenAddress,
      Example.Test.LiveRows,
      Example.Test.LookupItems,
      Example.Test.LookupItems.Item,
      Example.Test.NestedItems,
      Example.Test.NestedItems.Item,
      Example.Test.OffsetPages,
      Example.Test.OpenedRows,
      Example.Test.PickedLabels,
      Example.Test.PickedLabels.Label,
      Example.Test.PickedLabels.Labelling,
      Example.Test.PickedRows,
      Example.Test.PickedRows.Bin,
      Example.Test.PickedRows.Row,
      Example.Test.ProbedDestroys,
      Example.Test.RequiredAttachments,
      Example.Test.RequiredEntries,
      Example.Test.RequiredPicks,
      Example.Test.SecondLists,
      Example.Test.Secrets,
      Example.Test.ShadowedArguments,
      Example.Test.ShelvedCrates,
      Example.Test.ShelvedCrates.Item,
      Example.Test.ShelvedCrates.Shelf,
      Example.Test.SmallPages,
      Example.Test.TenantBroadcasts.Bin,
      Example.Test.TenantBroadcasts.Crate,
      Example.Test.TwoFileRows,
      Example.Test.WideOffsetPages,
      Example.Test.WordedPolicy
    ] do
  {:ok, _table} = Ash.DataLayer.Ets.TableManager.start(resource, nil)
end

# The bucket exports are written to. See `Example.Test.S3Stub`.
Example.Test.S3Stub.start()

# Under coverage, also instrument the library. It is the code under test, and it
# runs only through this app. Plain `mix test` skips this.
if Process.whereis(:cover_server) do
  [Mix.Project.build_path(), "lib", "ash_quick", "ebin"]
  |> Path.join()
  |> String.to_charlist()
  |> :cover.compile_beam_directory()
end
