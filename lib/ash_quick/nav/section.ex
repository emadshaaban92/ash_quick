defmodule AshQuick.Nav.Section do
  @moduledoc """
  A group, and the entries under it that the viewer may open. The sidebar
  and the grid draw sections.

  `:group` is `nil` for the one section that holds the entries in no group.
  The sidebar draws it without a heading. The grid skips it, because a tile
  is a group.
  """

  defstruct [:group, :entries]
end
