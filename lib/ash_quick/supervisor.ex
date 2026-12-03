defmodule AshQuick.Supervisor do
  @moduledoc """
  The supervisor of every process AshQuick runs. The host starts it as
  `AshQuick` (see `AshQuick.child_spec/1`).

  Put it in the host's supervision tree once, after the PubSub server and
  before the endpoint:

      children = [
        {Phoenix.PubSub, name: MyApp.PubSub},
        AshQuick,
        MyAppWeb.Endpoint
      ]

  It goes after the PubSub server because its processes use it. It goes
  before the endpoint so that no page is served before the list of
  signed-in tabs is running.

  Before it starts anything, it checks the configuration with
  `AshQuick.Config.validate!/0`. A wrong setting stops the application from
  starting, so it is not found by the first page that reads it.

  It runs three processes:

    * `AshQuick.BrowserSessionPresence`, the live list of signed-in tabs.
      It uses the PubSub server that the configured `:endpoint` names in
      its own configuration, so it needs no configuration. A host whose
      endpoint is configured under another application's name passes
      `pubsub_server:`:

          {AshQuick, pubsub_server: MyApp.PubSub}

    * `AshQuick.Impersonation.Revocations`, which remembers the
      impersonations ended from the console, so their tokens stop working.
      It uses the same PubSub server.
    * `AshQuick.Storage.Sweeper`, which deletes exports older than
      `:export_retention`.

  AshQuick is not an OTP application of its own, started by `mod:` before
  the host's, because the host's PubSub server does not exist yet at that
  point.

  Without it in the tree, the configuration is not checked and those three
  are missing. The mount logs a warning on each navigation and still serves
  the page.
  `AshQuick.LiveView.BrowserSessionsLive`, which reads the list, fails, and
  no export is ever deleted.
  """

  use Supervisor

  @doc false
  def start_link(opts) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl Supervisor
  def init(opts) do
    AshQuick.Config.validate!()

    children = [
      {AshQuick.BrowserSessionPresence, opts},
      {AshQuick.Impersonation.Revocations, opts},
      AshQuick.Storage.Sweeper
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
