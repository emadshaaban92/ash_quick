defmodule AshQuick.Impersonation.Revocations do
  @moduledoc """
  Remembers the impersonations that were ended from outside their tab,
  until their tokens would have expired anyway.

  An impersonation token is stateless. It is signed, and resolving it
  checks the signature, who created it and its age. So ending one from the
  console (`AshQuick.BrowserSessionPresence.revoke/1`) cannot depend on the
  tab dropping its token: a client that ignores the request would keep a
  token that still works. So the impersonation's id is recorded here, and
  `AshQuick.Impersonation.Token.resolve/2` refuses a token that names a
  recorded id.

  An entry is kept only until its token reaches
  `AshQuick.Config.impersonation_max_age/0`. After that the token is
  refused for its age alone. So the table holds only the impersonations
  ended within the last max age.

  ## In a cluster

  Every node keeps its own table, in ETS.

    * A revocation is written to the local table before `revoke/2` returns,
      so the node that ended it refuses the token at once.
    * It is broadcast on the PubSub server that
      `AshQuick.BrowserSessionPresence` uses, so every other node records
      it too.
    * When a node connects to another, each sends the other what it holds.
      So a node that joins later, or joins again after a netsplit, learns
      what was revoked before. A deploy that replaces nodes one at a time
      keeps the table.

  The table is in memory. It is lost when every node stops at the same
  time, or, on a single node, when this process restarts. After that, a
  revoked token that has not reached its max age works again. Lower
  `:impersonation_max_age` if that matters.

  It runs under `AshQuick` in the host's supervision tree. Without
  `AshQuick` in the tree nothing is revoked, and nothing can be: the
  console that revokes reads the list of live sessions, which runs beside
  this.
  """

  use GenServer

  alias AshQuick.Config

  @table __MODULE__
  @topic "ash_quick:impersonation_revocations"
  @purge_interval :timer.minutes(5)

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Records that impersonation `id`, which started at `started_at`, has ended.

  It is kept until its token would have expired, and copied to every node.
  """
  def revoke(id, %DateTime{} = started_at) when is_binary(id) do
    GenServer.call(__MODULE__, {:revoke, id, expires_at(started_at)})
  end

  @doc """
  Whether impersonation `id` has been revoked.

  `false` when this process is not running. Nothing can be revoked then.
  """
  def revoked?(id) when is_binary(id) do
    case :ets.lookup(@table, id) do
      [{^id, expires_at}] -> expires_at > now()
      [] -> false
    end
  rescue
    ArgumentError -> false
  end

  def revoked?(_id), do: false

  @impl GenServer
  def init(opts) do
    :ets.new(@table, [:named_table, :protected, read_concurrency: true])

    pubsub =
      Keyword.get_lazy(opts, :pubsub_server, &AshQuick.BrowserSessionPresence.pubsub_server/0)

    :ok = Phoenix.PubSub.subscribe(pubsub, @topic)
    # Nodes connect and reconnect at any time, so the sync runs on every
    # connection.
    :ok = :net_kernel.monitor_nodes(true)
    # Nodes already connected reply with what they hold.
    Phoenix.PubSub.broadcast_from(pubsub, self(), @topic, {:sync, self()})
    Process.send_after(self(), :purge, @purge_interval)

    {:ok, %{pubsub: pubsub}}
  end

  @impl GenServer
  def handle_call({:revoke, id, expires_at}, _from, state) do
    record([{id, expires_at}])
    Phoenix.PubSub.broadcast_from(state.pubsub, self(), @topic, {:revoked, [{id, expires_at}]})
    {:reply, :ok, state}
  end

  @impl GenServer
  def handle_info({:revoked, entries}, state) do
    record(entries)
    {:noreply, state}
  end

  # Both sides see the connection, so each asks the other.
  def handle_info({:nodeup, node}, state) do
    send({__MODULE__, node}, {:sync, self()})
    {:noreply, state}
  end

  def handle_info({:sync, from}, state) do
    send(from, {:revoked, :ets.tab2list(@table)})
    {:noreply, state}
  end

  def handle_info(:purge, state) do
    :ets.select_delete(@table, [{{:_, :"$1"}, [{:"=<", :"$1", now()}], [true]}])
    Process.send_after(self(), :purge, @purge_interval)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp record(entries) do
    now = now()
    :ets.insert(@table, Enum.filter(entries, fn {_id, expires_at} -> expires_at > now end))
  end

  # One second past the token's expiry. Whole seconds are kept here, so without
  # it the entry could expire before the token.
  defp expires_at(started_at) do
    DateTime.to_unix(started_at) + Config.impersonation_max_age() + 1
  end

  defp now, do: System.system_time(:second)

  @doc false
  def topic, do: @topic
end
