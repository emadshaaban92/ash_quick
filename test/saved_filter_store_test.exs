defmodule AshQuick.SavedFilter.StoreTest do
  use ExUnit.Case, async: true

  alias AshQuick.SavedFilter.Store

  defmodule CodeKeyed do
    @moduledoc false
    use Ash.Resource, domain: nil

    attributes do
      attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
    end
  end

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

    test "names a primary key that is not `id`, which a list's link could not name" do
      assert "#{inspect(CodeKeyed)}'s primary key is not `id`" in Store.violations(CodeKeyed)

      refute Enum.any?(Store.violations(AshQuick.Test.Actor), &(&1 =~ "primary key"))
    end
  end
end
