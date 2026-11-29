defmodule AshQuick.BrowserSession do
  @moduledoc """
  The sign-in of one browser tab: who is at it, since when, from where, and
  who they impersonate.

  This is not the session cookie. Every tab of a browser shares the cookie.
  Two tabs of one login are two browser sessions.

  A tab lives longer than the LiveView process behind it, because a refresh
  or a reconnect starts a new process. So `:id` is created in the browser
  and sent on every connect. `AshQuick.LiveView.Mount` builds this struct,
  and `AshQuick.BrowserSessionPresence.track_session/2` registers it.

  `:actor` is who the tab acts as. It is `nil` on an ordinary session, and
  set while impersonating. A tab that starts to impersonate is the same
  session in a new state. It keeps its id and its place in the list of
  live sessions.

  `:impersonation_id` is the impersonation's own id. It is created with the
  token, and is the same on every connection that sends the token. A
  revocation records it (`AshQuick.Impersonation.Revocations`). It is not
  the tab's `:id`: an impersonation on a tab can be ended, and the tab can
  later impersonate another person.

  A tab with no actor has no session. This is a signed-out tab, or a
  disconnected render, which has no connect params to carry an id. The
  assign is then `nil`, not a struct with empty fields.
  """

  defstruct [:id, :real_actor, :started_at, :ip, :actor, :impersonating_since, :impersonation_id]

  @doc "Whether this tab is acting as somebody other than whoever signed in."
  def impersonating?(%__MODULE__{actor: nil}), do: false
  def impersonating?(%__MODULE__{}), do: true
end
