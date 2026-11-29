defmodule AshQuick.Nav.Group do
  @moduledoc """
  A named set of paths, drawn as a sidebar heading and as one grid tile.

  A group holds paths, not entries. So the same path can be in more than
  one group: a price list can be under both Catalog and Finance without
  being declared twice. A path in a group does not have to be declared as
  an entry. A path the router serves a QuickView at is already an entry.

  The order matters. The grid links a tile to the first path in the list
  that the viewer may open, so put the main path of a group first.
  """

  defstruct [:label, :paths, :icon, __spark_metadata__: nil]
end
