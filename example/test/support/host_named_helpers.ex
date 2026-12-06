defmodule Example.Test.HostNamedHelpersLive.Quick do
  @moduledoc """
  A QuickView that defines helpers of its own under the names of
  `AshQuick.Components` functions, and must still compile.

  A local function with the same name and arity as an imported one is a
  compile error once it is called unqualified ("imported ... conflicts with
  local function"). `use AshQuick.LiveView.QuickView` imports no component,
  so every name is free. Compiling this module is half the test.
  `imported_components/0` is the other half: it shows what the `use` line
  imported from `AshQuick.Components`.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.DigitsOnly,
    list: [fields: [:code, :name]],
    details: [fields: [:code, :name]]

  def icon(assigns), do: ~H|<i data-own-icon>{@name}</i>|
  def button(assigns), do: ~H|<b data-own-button><.icon name={@name} /></b>|

  def own_button(assigns), do: ~H|<.button name={@name} />|

  def imported_components, do: Keyword.get(__ENV__.functions, AshQuick.Components, [])
end

defmodule Example.Test.HostCoreComponentsLive.Quick do
  @moduledoc """
  A QuickView that imports the host's own `CoreComponents`, which has
  `button/1`, `input/1`, `header/1` and `icon/1` like `AshQuick.Components`.

  Two imports of the same name and arity are a compile error once the name
  is called unqualified ("conflicting button/1 import"). Compiling this
  module is the test.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.DigitsOnly,
    list: [fields: [:code, :name]],
    details: [fields: [:code, :name]]

  import ExampleWeb.CoreComponents

  def save_button(assigns) do
    ~H"""
    <.button><.icon name="hero-check" /> Save</.button>
    """
  end
end
