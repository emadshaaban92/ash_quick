defmodule AshQuick.LiveView.Impersonation do
  @moduledoc """
  The commands that end a tab's impersonation, for a host's own markup.

  An impersonation lives in the browser tab. So a tab ends its own on the
  client: it drops the token and reconnects. Both commands here dispatch a
  DOM event that `attachAshQuick` (`assets/js/browser_session.js`) listens
  for. Ending somebody else's impersonation, from the live sessions page,
  is done on the server and does not depend on the client: see
  `AshQuick.BrowserSessionPresence.revoke/1`.

  Use these commands so that a host never writes the event names itself. A
  misspelled name gives a control that looks right and does nothing.

      <.link phx-click={AshQuick.LiveView.Impersonation.end_impersonation()}>
        End Impersonation
      </.link>

      <a href={~p"/sign-out"} phx-click={AshQuick.LiveView.Impersonation.clear_impersonation()}>
        Sign out
      </a>

  `AshQuick.LiveView.Components.ImpersonationBanner` already has a control
  that ends the impersonation. A host that renders the banner needs these
  commands only for other controls: a user menu, a mobile drawer, and
  every sign-out link.

  `AshQuick.LiveView.Mount` does the mount side of impersonation: it
  resolves the token, registers the tab and handles a revocation.
  """

  alias Phoenix.LiveView.JS

  # The event names `impersonation.js` listens for.
  @end_event "ash_quick:end-impersonation"
  @clear_event "ash_quick:clear-impersonation"

  @doc """
  Drops the tab's token and reconnects, so the tab mounts again as its real
  actor.

  Use it for an "End Impersonation" control.
  """
  def end_impersonation(js \\ %JS{}), do: JS.dispatch(js, @end_event)

  @doc """
  Drops the tab's token without reconnecting.

  Use it on a sign-out link. `sessionStorage` lasts longer than the session
  cookie, so a tab that signed out with its token would start the
  impersonation again at the next login.
  """
  def clear_impersonation(js \\ %JS{}), do: JS.dispatch(js, @clear_event)
end
