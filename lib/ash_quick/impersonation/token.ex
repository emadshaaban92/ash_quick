defmodule AshQuick.Impersonation.Token do
  @moduledoc """
  Impersonation for one browser tab: an actor who is allowed to browse as
  somebody else.

  An impersonation belongs to a browser tab, not to the actor's account.
  `sign/2` creates a token. The client keeps it in `sessionStorage` and
  sends it in the LiveSocket connect params. On every mount, `resolve/2`
  turns the token back into the impersonated actor and the session it
  belongs to. So two tabs can act as two different people at the same
  time, and closing a tab ends its impersonation.

  Only a browser tab impersonates. An API request authenticates with a
  bearer token and has no connect params. The token is read only in
  `on_mount`, from `Phoenix.LiveView.get_connect_params/1`.

  The token is signed, and tied to the actor who created it, so it does
  nothing in another person's browser. It is still only a claim made by
  the client, so `resolve/2` checks the impersonation policy again on every
  mount. An actor who loses the right loses it on the next navigation, not
  at the next login. The token gives no more than the session that created
  it already had, so it is no more sensitive than the session cookie.

  A token is stateless, so the server cannot take it back. To end an
  impersonation from outside the tab, the impersonation's id is recorded
  in `AshQuick.Impersonation.Revocations`, and `resolve/2` refuses a token
  that names a recorded id. A tab that is still connected when its token
  reaches `:impersonation_max_age` is ended at that moment by
  `AshQuick.LiveView.Mount`, not at its next mount.

  ## What a host sets up

  AshQuick generates the action that is authorized against, on the
  configured `:actor_resource` (see `AshQuick.Impersonation`). The host
  writes the policy on it, which says who may impersonate whom.

  Name the endpoint that signs the token, and add `AshQuick` to the
  application's supervision tree. That starts
  `AshQuick.BrowserSessionPresence`, the list of signed-in tabs:

      config :ash_quick, endpoint: MyAppWeb.Endpoint

  Then there are two places to start an impersonation:

    * A host page, usually the details page of the person to impersonate.
      It runs the action first, so the policy refuses whoever it should and
      the audit log records who did it. Then it calls `sign/2` and pushes
      the token to the browser as an `"impersonate"` event.
    * A route to `AshQuick.LiveView.BrowserSessionsLive`, which offers the
      same and needs no host code.

  `AshQuick.LiveView.Mount` resolves the token on mount and registers the
  tab, so a host that uses that stage needs no code for either.

  The client side is `assets/js/browser_session.js`. A host's `app.js` runs
  it through `withAshQuick` and `attachAshQuick` (imported from
  `ash_quick`).
  """

  alias AshQuick.Config
  alias AshQuick.Impersonation
  alias AshQuick.Impersonation.Revocations

  # A fixed salt, so only rotating the endpoint secret invalidates tokens.
  @salt "ash_quick:impersonation"

  @doc """
  Creates the token that lets one browser tab act as `target`.

  The token is tied to `real_actor`, so it works only in the session of the
  actor who created it.

  It also holds the id of the impersonation and the time it started. The
  token is the only part of an impersonation that lasts longer than one
  connection, so what must survive a refresh is kept in it.
  """
  def sign(real_actor, target) do
    Phoenix.Token.sign(endpoint!(), @salt, %{
      real_actor_id: identifier(real_actor),
      actor_id: identifier(target),
      session_id: Base.url_encode64(:crypto.strong_rand_bytes(9), padding: false),
      started_at: DateTime.utc_now()
    })
  end

  @doc """
  Resolves a tab's token to `{impersonated_actor, session}`, or `nil`.

  The session is a map with `:id` and `:started_at`, both set when the token
  was created. So every connection of the tab resolves to the same session.

  It returns `nil` when there is no token, the token expired, it was created
  for somebody else, the impersonation was ended from the console
  (`AshQuick.Impersonation.Revocations`), or the target was deleted or may
  no longer be impersonated. In all these cases the tab is only
  `real_actor`.

  The policy is checked here again, not trusted from the token. So a right
  lost since the token was created stops working on the next navigation.
  """
  def resolve(token, real_actor)

  def resolve(token, real_actor) when is_binary(token) and not is_nil(real_actor) do
    resource = Impersonation.resource!()
    real_actor_id = identifier(real_actor)

    with {:ok, %{real_actor_id: ^real_actor_id} = claims} <-
           Phoenix.Token.verify(endpoint!(), @salt, token, max_age: max_age()),
         %{actor_id: actor_id, session_id: session_id, started_at: started_at} <- claims,
         false <- Revocations.revoked?(session_id),
         {:ok, target} <- Ash.get(resource, actor_id, actor: real_actor),
         true <- Ash.can?({target, Impersonation.action()}, real_actor) do
      {target, %{id: session_id, started_at: started_at}}
    else
      _ -> nil
    end
  end

  def resolve(_token, _real_actor), do: nil

  @doc false
  # A token names a record of the actor resource by its primary key, so the key
  # must be a single field.
  def identifier(%resource{} = record) do
    case Ash.Resource.Info.primary_key(resource) do
      [field] ->
        Map.fetch!(record, field)

      fields ->
        raise ArgumentError,
              "#{inspect(resource)} has a composite primary key (#{inspect(fields)}), which " <>
                "an impersonation token cannot name. Impersonation needs an actor resource " <>
                "identified by a single field."
    end
  end

  defp max_age, do: Config.impersonation_max_age()

  defp endpoint! do
    Config.endpoint() ||
      raise ArgumentError, """
      Impersonation tokens are signed with an endpoint's secret, and none is \
      configured:

          config :ash_quick, endpoint: MyAppWeb.Endpoint
      """
  end
end
