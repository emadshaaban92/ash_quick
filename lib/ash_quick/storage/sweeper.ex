defmodule AshQuick.Storage.Sweeper do
  @moduledoc """
  Deletes old exports that nobody can download any more.

  An export is a whole list written to storage for one download, and its
  link lasts an hour. If nothing deleted them, the files would stay for
  ever. Each is a copy of the data that the records' policies do not
  protect. So once an hour, this process calls
  `AshQuick.Storage.sweep_exports/1`, which asks the configured storage to
  delete the files under `exports/` that are older than
  `AshQuick.Config.export_retention/0` (a day by default).

  It runs under `AshQuick` in the host's supervision tree, on every node.
  That is safe, because deleting a file that is already gone is not an
  error.

  Only a storage that implements `c:AshQuick.Storage.delete_expired/3` is
  swept. `AshQuick.Storage.Local` implements it. For a bucket, use a
  lifecycle rule on its `exports/` prefix, which the bucket runs itself.

  A sweep that fails is logged, and tried again an hour later. It never
  stops the process.
  """

  use GenServer

  require Logger

  @first_sweep :timer.minutes(1)
  @interval :timer.hours(1)

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl GenServer
  def init(_opts) do
    Process.send_after(self(), :sweep, @first_sweep)
    {:ok, nil}
  end

  @impl GenServer
  def handle_info(:sweep, state) do
    sweep()
    Process.send_after(self(), :sweep, @interval)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc "One sweep, now. Answers what `AshQuick.Storage.sweep_exports/1` did."
  def sweep do
    case AshQuick.Storage.sweep_exports() do
      {:ok, _deleted} = swept ->
        swept

      {:error, reason} = error ->
        Logger.warning("AshQuick could not sweep expired exports: #{inspect(reason)}")
        error
    end
  rescue
    exception ->
      Logger.warning("AshQuick could not sweep expired exports: " <> Exception.message(exception))

      {:error, exception}
  end
end
