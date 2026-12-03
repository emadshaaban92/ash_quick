defmodule AshQuick.LiveView.Mount do
  @moduledoc """
  The `on_mount` stage that reads what only the connection knows: who the
  tab is impersonating, and the address it came from.

  The host needs both to build its scope, and the session cookie holds
  neither. So this stage goes first:

      on_mount: [
        AshQuick.LiveView.Mount,
        {MyAppWeb.UserAuth, :assign_scope},
        {MyAppWeb.UserAuth, :require_user}
      ]

  The stages after it read what it found:

      scope =
        MyApp.Scope.new(
          actor: socket.assigns.current_user,
          impersonating: AshQuick.LiveView.Mount.actor(socket),
          ip: AshQuick.LiveView.Mount.ip(socket)
        )

  The actor it reads is `socket.assigns.current_user`, unless the host
  names another assign with `:actor_assign` (see `AshQuick.Config`). That
  assign must already be set when this stage runs, by whatever put the
  session on the socket.

  ## The browser session

  A tab names itself in the LiveSocket connect params. It creates an id,
  keeps it in `sessionStorage`, and sends it on every connect. So a session
  exists only once the client has connected. A disconnected render has no
  tab, and so it always runs as the real actor.

  The browser creates the id because the server cannot. After a refresh or
  a reconnect the server has a new process, and cannot tell it from a
  second tab. See `AshQuick.BrowserSession`.

  A tab whose client sends no id still gets a session if it is
  impersonating. The session is then identified by the token. So a host
  that serves an older `browser_session.js` keeps the way to end an
  impersonation, and only its ordinary sessions are missing from the list
  of live sessions.

  ## Impersonation

  A tab carries its impersonation in the same connect params
  (`AshQuick.Impersonation.Token`). A tab that impersonates is still the
  same session: it keeps its id and its place in the list of live
  sessions, and gains the actor it acts as.

  This mount refuses a token that expired, that somebody else created, that
  was ended from the console, or that was created before its holder lost
  the right to impersonate. A refused token is cleared from the tab, so
  the tab stops sending it. The tab is still registered as itself. The
  policy is checked again on every mount, so a right that was taken away
  stops working on the next navigation.

  The stage attaches two hooks:

    * `handle_params` registers the tab, and then keeps its current path up
      to date. Every signed-in tab gets this hook.

    * `handle_info` handles `AshQuick.BrowserSessionPresence.revoke/1` and
      the end of the token's life. When someone ends the session from
      another browser, or the token reaches `:impersonation_max_age` while
      the tab is connected, this hook sends the tab back to its page. That
      mount no longer accepts the token, so the tab is its real actor
      again, even if its client keeps the token. Only a tab that
      impersonates gets this hook. AshQuick does not end a login.

  ## Why the tab registers in `handle_params`

  `handle_params` runs once at mount and again on every navigation. So the
  hook that registers the tab also reports where it moved to, and
  `AshQuick.LiveView.BrowserSessionsLive` can show who is signed in and
  which page each tab is on. This helps when a person asks for help with a
  page they cannot describe.

  The hook reports the whole path with its query, because a QuickView keeps
  the search, the filters and the record being edited there.

  It costs one `Phoenix.Presence` update for each navigation. The update is
  what tells the people watching about the change.

  **This records where signed-in tabs are. Who may read it is not decided
  here.** The list of live sessions checks the host's own `:impersonate`
  policy for every row: you may see where somebody is exactly when you may
  impersonate them. So to narrow what can be seen, narrow that policy.

  A LiveView that is not mounted at the router has no `handle_params`, and
  LiveView refuses the hook. Such a mount registers once, without a path.

  ## The IP

  `config :ash_quick, client_ip: ...` says where the address is read from.
  It is read at connect time, so `runtime.exs` can set it. The default,
  `:peer`, is the address of whatever opened the connection. A header is
  used only when `:client_ip` names one:

      config :ash_quick, client_ip: {:header, "x-real-ip"}

  **Name a header only when nothing but your proxy can reach the app.**
  Anyone who can reach the app can set the header to any value, and that
  value is then recorded in their audit rows and browser sessions.

  AshQuick takes the last entry of the header's last occurrence. It does
  not follow a chain of proxies. Finding the client behind what is in front
  of your proxy (a WAF, a CDN) is the proxy's job, in its own
  trusted-proxies setting, and the header it sets should hold that one
  answer. For anything a header cannot do, name a
  `{module, function, args}`. See `AshQuick.Config.client_ip/0` for the
  three forms.

  A controller reads the same address from its `Plug.Conn` with
  `AshQuick.ClientIp.from_conn/1`. Build the controller's scope from that,
  not from `conn.remote_ip`. Otherwise a host behind a proxy records the
  proxy's address on every write a controller makes.

  The endpoint needs both keys:

      socket "/live", Phoenix.LiveView.Socket,
        websocket: [connect_info: [:peer_data, :x_headers, session: @session_options]]

  A missing key raises no error. `connect_ip/1` returns `nil`, and every
  audited write records no address. So assert in a test that
  `connect_info_violations/1` is empty. See also
  `AshQuick.Scope.contract_violations/1`. The `:client_ip` setting itself
  is checked when `AshQuick` starts (`AshQuick.Config.validate!/0`).
  """

  alias AshQuick.BrowserSession
  alias AshQuick.BrowserSessionPresence
  alias AshQuick.ClientIp
  alias AshQuick.Config
  alias AshQuick.Impersonation.Token
  alias Phoenix.Component
  alias Phoenix.LiveView

  @session_assign :ash_quick_browser_session
  @ip_assign :ash_quick_connect_ip
  @path_private :ash_quick_path

  @required_connect_info [:peer_data, :x_headers]

  @doc """
  Finds the tab's browser session and the connection's address, and assigns
  both.

  It assigns them even when nobody is signed in, so `ip/1` still returns the
  address.
  """
  def on_mount(:default, _params, _session, socket) do
    real_actor = socket.assigns[Config.actor_assign()]
    # Read once per mount, so a configured `{module, function, args}` runs once.
    ip = connect_ip(socket)
    {session, socket} = resolve(socket, real_actor, ip)

    {:cont,
     socket
     |> Component.assign(@session_assign, session)
     |> Component.assign(@ip_assign, ip)
     |> attach_hooks(session)}
  end

  @doc """
  The actor this tab impersonates, or `nil` when it impersonates nobody.

  The host passes it to its scope as the impersonated actor.
  """
  def actor(socket) do
    case browser_session(socket) do
      %BrowserSession{actor: actor} -> actor
      nil -> nil
    end
  end

  @doc """
  The tab's session, or `nil` when nobody is signed in or the tab sent no
  id and no token.

  See `AshQuick.BrowserSession`.
  """
  def browser_session(socket), do: socket.assigns[@session_assign]

  @doc """
  The address this connection came from, as `connect_ip/1` found it on
  mount.

  It is set on the disconnected render too: that render reads the request,
  and the connected one reads the socket. It is `nil` when the source that
  `:client_ip` names has no address, such as an endpoint with neither
  `:x_headers` nor `:peer_data`.
  """
  def ip(socket), do: socket.assigns[@ip_assign]

  @doc """
  The address `socket` connected from, read from the source `:client_ip`
  names.

  This is the peer address unless configured otherwise. See
  `AshQuick.Config.client_ip/0`. It is `nil` when that source has no
  address. Raises as `AshQuick.ClientIp.resolve/1` does.

  The mount calls this once and assigns the result, so read it with `ip/1`.
  """
  def connect_ip(socket) do
    ClientIp.resolve(%{
      peer_data: LiveView.get_connect_info(socket, :peer_data),
      x_headers: LiveView.get_connect_info(socket, :x_headers)
    })
  end

  @doc """
  What `endpoint` is missing for `connect_ip/1`, as a list of sentences. The
  list is empty when nothing is missing.

  AshQuick never calls this. At runtime, a missing `connect_info` key looks
  the same as a request that had no address. So assert in a test that this
  list is empty.
  """
  def connect_info_violations(endpoint) when is_atom(endpoint) do
    cond do
      not Code.ensure_loaded?(endpoint) ->
        ["#{inspect(endpoint)} is not a loadable module."]

      not function_exported?(endpoint, :__sockets__, 0) ->
        ["#{inspect(endpoint)} is not a Phoenix endpoint, so it declares no sockets."]

      true ->
        live_socket_violations(endpoint)
    end
  end

  defp live_socket_violations(endpoint) do
    case Enum.filter(endpoint.__sockets__(), &live_socket?/1) do
      [] ->
        [
          "#{inspect(endpoint)} declares no Phoenix.LiveView.Socket, so nothing " <>
            "mounts through it."
        ]

      sockets ->
        Enum.flat_map(sockets, &transport_violations(endpoint, &1))
    end
  end

  defp live_socket?({_path, Phoenix.LiveView.Socket, _opts}), do: true
  defp live_socket?(_socket), do: false

  defp transport_violations(endpoint, {path, _module, opts}) do
    for transport <- [:websocket, :longpoll],
        config = Keyword.get(opts, transport),
        config,
        missing = missing_connect_info(config),
        missing != [] do
      "#{inspect(endpoint)} serves #{path} over #{transport} without " <>
        "#{Enum.map_join(missing, " or ", &inspect/1)} in `:connect_info`, so " <>
        "`#{inspect(__MODULE__)}.connect_ip/1` has nothing to read and every " <>
        "audited write records no IP."
    end
  end

  # `true` means default transport options, which give no connect info.
  defp missing_connect_info(true), do: @required_connect_info

  defp missing_connect_info(config) when is_list(config) do
    declared = Keyword.get(config, :connect_info, [])
    Enum.reject(@required_connect_info, &(&1 in declared))
  end

  defp missing_connect_info(_config), do: @required_connect_info

  # Nobody is signed in, so there is no session.
  defp resolve(socket, nil, _ip), do: {nil, socket}

  defp resolve(socket, real_actor, ip) do
    case LiveView.get_connect_params(socket) do
      params when is_map(params) ->
        {impersonation, socket} = impersonation(params, socket, real_actor)
        {session(params, impersonation, real_actor, ip), socket}

      # A disconnected render has no params, so it is always the real actor.
      _params ->
        {nil, socket}
    end
  end

  # `nil` means no token or a refused one. For a refused one the tab is told to
  # stop sending it.
  defp impersonation(%{"impersonation" => token}, socket, real_actor) when is_binary(token) do
    case Token.resolve(token, real_actor) do
      nil -> {nil, LiveView.push_event(socket, "clear-impersonation", %{})}
      resolved -> {resolved, socket}
    end
  end

  defp impersonation(_params, socket, _real_actor), do: {nil, socket}

  # The tab names itself in the connect params.
  defp session(%{"tab" => %{"id" => id} = tab}, impersonation, real_actor, ip)
       when is_binary(id) do
    build(id, opened_at(tab), impersonation, real_actor, ip)
  end

  # A tab that does not name itself (an older `browser_session.js`) is still
  # identified by its impersonation, so it can still be revoked.
  defp session(
         _params,
         {_actor, %{id: id, started_at: started_at}} = impersonation,
         real_actor,
         ip
       ) do
    build(id, started_at, impersonation, real_actor, ip)
  end

  # No tab id and no impersonation: no session.
  defp session(_params, nil, _real_actor, _ip), do: nil

  defp build(id, started_at, impersonation, real_actor, ip) do
    %BrowserSession{
      id: id,
      real_actor: real_actor,
      started_at: started_at,
      ip: ip
    }
    |> impersonating(impersonation)
  end

  defp impersonating(%BrowserSession{} = session, nil), do: session

  # Impersonation is a state of the session: same tab and id. Its start time
  # comes from the signed token.
  defp impersonating(%BrowserSession{} = session, {actor, %{id: id, started_at: started_at}}) do
    %BrowserSession{
      session
      | actor: actor,
        impersonating_since: started_at,
        impersonation_id: id
    }
  end

  # When the tab says it was opened. Only shown, never trusted. A value that
  # does not parse counts as now.
  defp opened_at(%{"started_at" => started_at}) when is_binary(started_at) do
    case DateTime.from_iso8601(started_at) do
      {:ok, at, _offset} -> at
      {:error, _reason} -> DateTime.utc_now()
    end
  end

  defp opened_at(_tab), do: DateTime.utc_now()

  defp attach_hooks(socket, nil), do: socket

  defp attach_hooks(socket, %BrowserSession{} = session) do
    socket
    |> attach_revoke_hook(session)
    |> attach_tracking_hook(session)
  end

  # A tab that is not impersonating has nothing to revoke.
  defp attach_revoke_hook(socket, %BrowserSession{actor: nil}), do: socket

  # An impersonation ends when it is revoked from the live sessions page or when
  # the token reaches its max age. The tab is told to drop its token and is sent
  # back to its page, where the mount no longer accepts the token.
  defp attach_revoke_hook(socket, %BrowserSession{impersonating_since: since}) do
    schedule_expiry(since)

    LiveView.attach_hook(socket, :ash_quick_end_impersonation, :handle_info, fn
      :end_impersonation, socket ->
        {:halt, end_impersonation(socket)}

      _message, socket ->
        {:cont, socket}
    end)
  end

  defp end_impersonation(socket) do
    socket = LiveView.push_event(socket, "end-impersonation", %{})

    case socket.private[@path_private] do
      path when is_binary(path) -> LiveView.redirect(socket, to: path)
      # A LiveView not mounted at the router has no path to go back to.
      _path -> socket
    end
  end

  # One second past the token's max age, so the remount finds it expired.
  defp schedule_expiry(%DateTime{} = since) do
    expires_at = DateTime.add(since, Config.impersonation_max_age() + 1, :second)
    delay = max(DateTime.diff(expires_at, DateTime.utc_now(), :millisecond), 0)
    Process.send_after(self(), :end_impersonation, delay)
  end

  defp schedule_expiry(_since), do: :ok

  # One hook registers the tab and then reports its path.
  defp attach_tracking_hook(%{router: nil} = socket, session) do
    track(session, nil)
    socket
  end

  defp attach_tracking_hook(socket, session) do
    LiveView.attach_hook(socket, :ash_quick_track_browser_session, :handle_params, fn
      _params, uri, socket ->
        path = path(uri)
        track(session, path)
        # An ended impersonation sends the tab back here.
        {:cont, LiveView.put_private(socket, @path_private, path)}
    end)
  end

  defp track(session, path), do: BrowserSessionPresence.track_session(session, path)

  # The query is kept, because a QuickView keeps its search, filters, page and
  # open modal there.
  defp path(uri) when is_binary(uri) do
    case URI.parse(uri) do
      %URI{path: path, query: nil} -> path
      %URI{path: path, query: query} -> path <> "?" <> query
    end
  end

  defp path(_uri), do: nil
end
