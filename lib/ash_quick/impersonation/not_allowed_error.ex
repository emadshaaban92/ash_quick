defmodule AshQuick.Impersonation.NotAllowedError do
  @moduledoc """
  Raised when somebody tries to end an impersonation session that they
  could not have started.

  `AshQuick.LiveView.BrowserSessionsLive` raises this, and does not show a
  flash. A host may replace the layout that draws the flash for users with
  no role or deactivated users, and its route gate lets those users
  through. `plug_status: 403` sets the status when this is raised in an
  HTTP request.
  """

  defexception message: "You are not allowed to end that impersonation session.",
               plug_status: 403,
               session_id: nil,
               actor: nil
end
