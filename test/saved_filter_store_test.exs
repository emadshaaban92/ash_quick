defmodule AshQuick.SavedFilter.StoreTest do
  use ExUnit.Case, async: true

  alias AshQuick.SavedFilter.Store

  doctest Store

  describe "violations/1" do
    test "refuses a module that is not a resource" do
      assert Store.violations(String) == ["String is not an Ash resource"]
    end

    test "names each attribute and action a resource lacks" do
      violations = Store.violations(AshQuick.Test.Actor)

      for attribute <- Store.fields() -- [:name] do
        assert "AshQuick.Test.Actor has no `#{attribute}` attribute" in violations
      end

      assert Enum.any?(violations, &(&1 =~ "`create` action"))
    end
  end
end
