defmodule AshQuick.Nav.Entry do
  @moduledoc """
  One place a user can go to: a path, its label, and its icon.

  The nav is made of entries, not QuickViews. A QuickView is an entry that
  fills itself in: its `:label` comes from its resource, and its `:icon` is
  a default. So most QuickViews need no declaration. Everything else a host
  routes (a scan page, a dashboard, a bulk importer) is an entry too, and
  must be declared.

  `:resource` is not declared. It is read from the route the path is served
  at, and a default label is built from it.
  """

  defstruct [:path, :label, :icon, :resource, __spark_metadata__: nil]
end
