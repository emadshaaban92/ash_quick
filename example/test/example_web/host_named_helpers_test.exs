defmodule ExampleWeb.HostNamedHelpersTest do
  @moduledoc """
  A QuickView's own helpers and imports keep their names. See
  `Example.Test.HostNamedHelpersLive.Quick` and
  `Example.Test.HostCoreComponentsLive.Quick`: this file only checks that
  the modules built and that each name resolves to the host's function.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Example.Test.HostCoreComponentsLive
  alias Example.Test.HostNamedHelpersLive

  test "a QuickView can define its own button/1 and icon/1" do
    html = render_component(&HostNamedHelpersLive.Quick.own_button/1, name: "mine")

    assert html =~ "data-own-button"
    assert html =~ "data-own-icon"
    assert html =~ "mine"
  end

  # An import here is a name every host QuickView loses for its own functions
  # and for its other imports.
  test "a QuickView imports nothing from AshQuick.Components" do
    assert HostNamedHelpersLive.Quick.imported_components() == []
  end

  test "a QuickView can import the host's CoreComponents and call button/1" do
    html = render_component(&HostCoreComponentsLive.Quick.save_button/1, %{})

    assert html =~ "<button"
    assert html =~ "Save"
  end
end
