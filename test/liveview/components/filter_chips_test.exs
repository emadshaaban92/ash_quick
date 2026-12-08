defmodule AshQuick.LiveView.Components.FilterChipsTest do
  use ExUnit.Case, async: true

  alias AshQuick.LiveView.Components.FilterChips

  describe "plain_text/1" do
    test "takes off the markup and reads the entities back" do
      assert FilterChips.plain_text(~s(<span class="a">Name</span> is <b>A &amp; B &lt;c&gt;</b>)) ==
               "Name is A & B <c>"
    end

    # What `config :phoenix_live_view, debug_heex_annotations: true` writes
    # around every component, in a host's dev build.
    test "leaves out the comments a dev build writes around a component" do
      html =
        ~s[<!-- <AshQuick.Components.icon> lib/components.ex:10 (ash_quick) -->] <>
          ~s[<span>Code</span><!-- </AshQuick.Components.icon> --> starts with <b>SF</b>]

      assert FilterChips.plain_text(html) == "Code starts with SF"
    end
  end
end
