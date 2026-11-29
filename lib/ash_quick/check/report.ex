defmodule AshQuick.Check.Report do
  @moduledoc """
  The result of a run of `mix ash_quick.check`: what it found, and what it
  could not check.

  `skipped` lists the checks that did not run. Without it, a host with no
  nav configured, or whose access control has no `all_routes/0`, would read
  an empty `findings` as a pass for checks that never ran. Each entry is
  `{check_group, reason}`, and `AshQuick.Check.format/1` prints them beside
  the findings.
  """

  alias AshQuick.Check.Finding

  @type t :: %__MODULE__{findings: [Finding.t()], skipped: [{atom(), String.t()}]}

  defstruct findings: [], skipped: []
end
