defmodule AshQuick.BrowserSessionPresence do
  @moduledoc """
  The live list of the browser tabs that are signed in now, and the page
  each one is on.

  A browser session lives in the tab (see `AshQuick.BrowserSession`), and
  no table records who is looking at what right now. So each session is
  tracked on the LiveView process behind its tab. A closed tab, a dropped
  connection or a lost node removes its entry, so nothing needs cleaning
  up.

  Entries are keyed by the person at the browser, so all of one person's
  tabs are grouped. The metadata of each tab says who it acts as. That is
  the same person, unless the tab impersonates.

  A tab lives longer than its LiveView process, because a refresh or a
  reconnect starts a new one. So the unit here is the tab. Every connection
  of a tab is tracked under the id its browser created, and `sessions/0`
  lists the session once, however many of its processes are running. The
  path comes from the newest connection.

  `revoke/1` ends an impersonation from outside the tab, and the tab cannot
  refuse. It only ends impersonations: it refuses an id that names an
  ordinary session, because AshQuick does not end a login.

  ## Using it

  This is a `Phoenix.Presence`, started by `AshQuick.Supervisor`. The host
  puts `AshQuick` in its supervision tree, and this starts with it.

  It uses the PubSub server that the configured `:endpoint` names in its
  own configuration, which is the one the host's LiveViews already use. So
  it needs no configuration. A host whose endpoint is configured under
  another application's name passes `pubsub_server:` to `AshQuick`.

  Without `AshQuick` in the tree, only this list is missing. The mount that
  registers tabs logs a warning on each navigation and still serves the
  page. Only the page that reads the list fails.

  A host does not call the functions here. `AshQuick.LiveView.Mount`
  registers each tab, and `AshQuick.LiveView.BrowserSessionsLive` reads the
  list.
  """

  use Phoenix.Presence, otp_app: :ash_quick

  alias AshQuick.BrowserSession
  alias AshQuick.Config
  alias AshQuick.Impersonation.Revocations

  require Logger

  @topic "ash_quick:browser_sessions"

  # `Phoenix.Presence` needs the PubSub server in the child spec, but the
  # endpoint's `config/1` cannot be read before the endpoint starts. So it is
  # read from the application environment.
  defoverridable child_spec: 1

  def child_spec(opts) do
    super(Keyword.put_new_lazy(opts, :pubsub_server, &pubsub_server/0))
  end

  @doc "The PubSub topic the presence diffs are broadcast on."
  def topic, do: @topic

  @doc "Subscribes the caller to join/leave diffs on the register's topic."
  def subscribe, do: Phoenix.PubSub.subscribe(pubsub_server(), @topic)

  @doc false
  # Also used by `AshQuick.Impersonation.Revocations`.
  def pubsub_server do
    endpoint = Config.endpoint() || raise ArgumentError, no_endpoint()
    app = Application.get_application(endpoint)

    Keyword.get(Application.get_env(app, endpoint, []), :pubsub_server) ||
      raise ArgumentError, """
      #{inspect(__MODULE__)} rides the PubSub server #{inspect(endpoint)} is \
      configured with, and its configuration names none. Configure one on the \
      endpoint, or pass it where the host starts AshQuick:

          {AshQuick, pubsub_server: MyApp.PubSub}
      """
  end

  defp no_endpoint do
    """
    #{inspect(__MODULE__)} rides the PubSub server of the configured endpoint, \
    and none is configured:

        config :ash_quick, endpoint: MyAppWeb.Endpoint
    """
  end

  @doc """
  Registers this LiveView process as a connection of a signed-in tab, and
  records the path it is on.

  It takes the session `AshQuick.LiveView.Mount` built, not the host's
  scope.

  It is called once for each navigation. The first call registers the
  connection, and each later call updates the path.
  """
  def track_session(%BrowserSession{real_actor: real_actor} = session, path) do
    track_or_update(identifier(real_actor), %{
      # The tab's own id, made in the browser. Two processes with the same id
      # are one tab reconnecting.
      session_id: session.id,
      # `revoke/1` sends to this pid, so a session can be ended from another
      # node.
      pid: self(),
      real_actor_label: label(real_actor),
      # Two people can share a label, so the display hint is kept too.
      real_actor_hint: hint(real_actor),
      # All three are nil unless the tab is impersonating.
      actor_id: identifier(session.actor),
      actor_label: label(session.actor),
      actor_hint: hint(session.actor),
      impersonating_since: session.impersonating_since,
      # `revoke/1` records this id so the token stops working.
      impersonation_id: session.impersonation_id,
      started_at: session.started_at,
      ip: session.ip,
      path: path,
      # When this connection last reported. `sessions/0` picks the newest
      # connection by it.
      at: DateTime.utc_now()
    })
  end

  # `track/4` refuses a second call for the same process, and then the entry is
  # updated. Any other failure is ignored: the register is not worth failing a
  # page load.
  defp track_or_update(key, meta) do
    case track(self(), @topic, key, meta) do
      {:ok, _ref} -> :ok
      {:error, {:already_tracked, _pid, _topic, _key}} -> move(key, meta)
      {:error, reason} -> warn(reason)
    end
  rescue
    # The tracker raises when it is not started. That is ignored too, so a host
    # that left `AshQuick` out of its tree still serves pages.
    error -> unsupervised(error)
  end

  defp move(key, meta) do
    case update(self(), @topic, key, meta) do
      {:ok, _ref} -> :ok
      {:error, reason} -> warn(reason)
    end
  end

  defp warn(reason) do
    Logger.warning("could not track browser session: #{inspect(reason)}")
    :ok
  end

  defp unsupervised(error) do
    Logger.warning("""
    could not track browser session: #{Exception.message(error)}

    AshQuick has to be in the host's supervision tree, after the PubSub \
    server and before the endpoint:

        children = [
          {Phoenix.PubSub, name: MyApp.PubSub},
          AshQuick,
          MyAppWeb.Endpoint
        ]
    """)

    :ok
  end

  @doc """
  Every signed-in tab open across the cluster, most recent first.

  There is one entry for each session. `:pids` holds the processes of the
  session. There is more than one only for the short time the old process
  of a reconnecting tab takes to stop. `:path` always starts with exactly
  one slash, so it always names a page on this site.
  """
  def sessions do
    @topic
    |> list()
    |> Enum.flat_map(fn {real_actor_id, %{metas: metas}} ->
      metas
      |> Enum.group_by(& &1.session_id)
      |> Enum.map(fn {_session_id, connections} -> session(real_actor_id, connections) end)
    end)
    |> Enum.sort_by(& &1.started_at, {:desc, DateTime})
  end

  defp session(real_actor_id, connections) do
    # The path and address belong to the connection, so the newest one is used.
    # A reconnecting tab briefly has two.
    meta = Enum.max_by(connections, & &1.at, DateTime)

    %{
      id: meta.session_id,
      real_actor_id: real_actor_id,
      real_actor_label: meta.real_actor_label,
      # A node on an older release may report a meta without the hint.
      real_actor_hint: Map.get(meta, :real_actor_hint),
      actor_id: meta.actor_id,
      actor_label: meta.actor_label,
      actor_hint: Map.get(meta, :actor_hint),
      impersonating?: not is_nil(meta.actor_id),
      impersonating_since: meta.impersonating_since,
      impersonation_id: Map.get(meta, :impersonation_id),
      started_at: meta.started_at,
      ip: meta.ip,
      path: local_path(meta.path),
      pids: Enum.map(connections, & &1.pid)
    }
  end

  # The path came from the browser and is rendered as a link. A leading `//`,
  # backslash or whitespace could point at another origin, so the start is
  # collapsed to one slash. Done on read, so paths tracked by an older release
  # are covered too.
  defp local_path(nil), do: nil
  defp local_path(path) when is_binary(path), do: Regex.replace(~r{\A[/\\\s]*}u, path, "/")

  @doc """
  Ends the impersonation on session `id`.

  The id is looked up in the tracked sessions, and the session must be
  impersonating. An id that names an ordinary session is refused, so an
  event pushed by hand cannot end a login.

  The server ends the impersonation, not the tab. First the impersonation
  is recorded in `AshQuick.Impersonation.Revocations`, so its token stops
  working on every node. Then every process that uses the token is told:
  the session's own, and any other tab that holds a copy. Each tab goes
  back to its page as its real actor. A client that keeps its token is
  refused at its next mount anyway.
  """
  def revoke(id) when is_binary(id) do
    sessions = sessions()

    case Enum.find(sessions, &(&1.id == id and &1.impersonating?)) do
      %{} = session ->
        revoke_token(session)
        Enum.each(holders(sessions, session), &send(&1, :end_impersonation))
        :ok

      nil ->
        :error
    end
  end

  # Every process using the same token, such as a duplicated tab.
  defp holders(sessions, %{impersonation_id: id, pids: pids}) when is_binary(id) do
    sessions
    |> Enum.filter(&(&1.impersonation_id == id))
    |> Enum.flat_map(& &1.pids)
    |> Enum.concat(pids)
    |> Enum.uniq()
  end

  defp holders(_sessions, %{pids: pids}), do: pids

  # A node on an older release may report a session without the id. Its
  # processes are still told to end.
  defp revoke_token(%{impersonation_id: id, impersonating_since: %DateTime{} = since})
       when is_binary(id),
       do: Revocations.revoke(id, since)

  defp revoke_token(_session), do: :ok

  # The resource's declared label, as everywhere else in AshQuick.
  defp label(nil), do: nil

  defp label(record) do
    AshQuick.Info.display_value(record) || to_string(identifier(record))
  end

  defp hint(nil), do: nil
  defp hint(record), do: AshQuick.Info.display_hint_value(record)

  defp identifier(nil), do: nil
  defp identifier(record), do: AshQuick.Impersonation.Token.identifier(record)
end
