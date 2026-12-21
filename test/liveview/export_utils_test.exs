defmodule AshQuick.LiveView.ExportUtilsTest do
  use ExUnit.Case, async: true

  import ExUnitProperties

  alias AshQuick.LiveView.ExportUtils

  describe "neutralize/1" do
    test "writes a cell that starts like a formula behind a quote" do
      for text <- ["=1+1", "+cmd|' /C calc'!A0", "-2+3", "@SUM(A1:A2)", "\t=1", "\r=1"] do
        assert ExportUtils.neutralize(text) == "'" <> text
      end
    end

    test "leaves a number alone, signed or not" do
      for text <- ["-5", "+5", "-5.25", "+1.0e3", "42"] do
        assert ExportUtils.neutralize(text) == text
      end
    end

    test "leaves ordinary text alone, wherever a trigger sits past its start" do
      for text <- ["", "Tent", "a=b", "x@example.test", "5-3", " =1"] do
        assert ExportUtils.neutralize(text) == text
      end
    end

    property "only a cell that starts like a formula and is no number is quoted" do
      cell =
        StreamData.map(
          {StreamData.member_of(["", "=", "+", "-", "@", "\t", "\r"]),
           StreamData.one_of([
             StreamData.string(:printable, max_length: 10),
             StreamData.string([?0..?9, ?., ?e, ?+, ?-], max_length: 6)
           ])},
          fn {first, rest} -> first <> rest end
        )

      check all text <- cell, max_runs: 1_000 do
        written = ExportUtils.neutralize(text)

        # The pattern is what keeps a formula out. `Float.parse/1` alone would
        # only say that `neutralize/1` agrees with itself.
        if written =~ ~r/\A[=+\-@\t\r]/,
          do: assert(written =~ ~r/\A[+-]\d+(\.\d+)?(e[+-]?\d+)?\z/)

        if text =~ ~r/\A[=+\-@\t\r]/ and not match?({_number, ""}, Float.parse(text)),
          do: assert(written == "'" <> text),
          else: assert(written == text)
      end
    end
  end
end
