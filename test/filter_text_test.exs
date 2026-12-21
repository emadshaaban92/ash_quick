defmodule AshQuick.FilterTextTest do
  use ExUnit.Case, async: true

  import ExUnitProperties

  alias AshQuick.FilterText
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.Test.Generators

  doctest AshQuick.FilterText

  defp rows(text) when text in [nil, ""], do: []

  defp rows(text) do
    for row <- text |> CustomFilter.from_string() |> CustomFilter.leaves(),
        do: {row.field_name, row.operator, row.value}
  end

  # What a host keeps: no filter, or one a list reads.
  defp kept_text do
    StreamData.one_of([
      StreamData.member_of([nil, ""]),
      Generators.filter()
      |> StreamData.filter(&CustomFilter.within_bounds?/1, 100)
      |> StreamData.map(&CustomFilter.to_string!/1)
    ])
  end

  defp comparison do
    value =
      StreamData.one_of([
        StreamData.filter(Generators.text(), &(&1 != "")),
        StreamData.integer(),
        StreamData.float(),
        StreamData.boolean()
      ])

    StreamData.one_of([
      StreamData.tuple({StreamData.member_of([:equals, :not_equals, :gt, :contains]), value}),
      StreamData.tuple(
        {StreamData.member_of([:in, :not_in, :has_any]),
         StreamData.list_of(value, min_length: 1, max_length: 3)}
      ),
      StreamData.constant({:is_nil, nil})
    ])
  end

  describe "narrow/4" do
    test "holds each value as the filter form writes it" do
      {:ok, text} = FilterText.narrow(nil, :active, :equals, true)
      {:ok, text} = FilterText.narrow(text, :stage, :in, [:draft, :live])
      {:ok, text} = FilterText.narrow(text, :placed_on, :on, ~D[2026-03-04])
      {:ok, text} = FilterText.narrow(text, :placed_at, :gte, ~U[2026-03-04 05:06:07Z])
      {:ok, text} = FilterText.narrow(text, :total, :lt, Decimal.new("1E+2"))
      {:ok, text} = FilterText.narrow(text, :rate, :gt, 1.5)
      {:ok, text} = FilterText.narrow(text, :note, :is_nil)

      assert rows(text) == [
               {"active", "equals", "true"},
               {"stage", "in", ["draft", "live"]},
               {"placed_on", "on", "2026-03-04"},
               {"placed_at", "gte", "2026-03-04T05:06:07Z"},
               {"total", "lt", "100"},
               {"rate", "gt", "1.5"},
               {"note", "is_nil", ""}
             ]
    end

    test "a filter that matches any of its rows is kept whole beside the new row" do
      any =
        %CustomFilter{
          uuid: "root",
          operator: "or",
          children: [
            %CustomFilter{uuid: "a", field_name: "code", operator: "equals", value: "A"},
            %CustomFilter{uuid: "b", field_name: "code", operator: "equals", value: "B"}
          ]
        }
        |> CustomFilter.to_string!()

      {:ok, text} = FilterText.narrow(any, :active, :equals, true)

      assert %CustomFilter{
               operator: "and",
               children: [%{operator: "or"}, %{field_name: "active"}]
             } =
               CustomFilter.from_string(text)
    end

    property "adds one row to those a filter holds, and the same row only once" do
      check all text <- kept_text(),
                field <- StreamData.member_of([:active, {:customer, :name}]),
                {operator, value} <- comparison(),
                max_runs: 500 do
        with {:ok, narrowed} <- FilterText.narrow(text, field, operator, value) do
          {:ok, alone} = FilterText.narrow(nil, field, operator, value)

          assert rows(narrowed) == rows(text) ++ rows(alone)
          assert FilterText.narrow(narrowed, field, operator, value) == {:ok, narrowed}
        end
      end
    end

    test "refuses an operator, a value or a field no row can hold" do
      # Called through `apply/3`: the compiler refuses these arguments by type.
      narrow = &apply(FilterText, :narrow, [nil | &1])

      assert_raise ArgumentError, ~r/operator/, fn -> narrow.([:code, :eq, "A"]) end
      assert_raise ArgumentError, ~r/operator/, fn -> narrow.([:code, :has_key, nil]) end
      assert_raise ArgumentError, ~r/cannot take/, fn -> narrow.([:code, :equals, ["A"]]) end
      assert_raise ArgumentError, ~r/cannot hold/, fn -> narrow.([:code, :equals, %{}]) end
      assert_raise ArgumentError, ~r/field/, fn -> narrow.(["code", :equals, "A"]) end
    end

    test "its doc names every operator a row can hold" do
      {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(FilterText)
      [doc] = for {{:function, :narrow, 4}, _, _, %{"en" => doc}, _} <- docs, do: doc

      for operator <- CustomFilter.operators() -- AshQuick.LiveView.MapFilter.key_operators() do
        assert doc =~ "`:#{operator}`"
      end
    end

    test "refuses a value that filters by nothing" do
      narrow = &apply(FilterText, :narrow, [nil | &1])

      for {operator, value} <- [
            {:equals, ""},
            {:equals, nil},
            {:contains, ""},
            {:in, []},
            {:in, [""]},
            {:not_in, [""]},
            {:has_any, []},
            {:on, nil}
          ] do
        assert_raise ArgumentError, ~r/needs a value/, fn -> narrow.([:code, operator, value]) end
      end

      assert {:ok, _text} = FilterText.narrow(nil, :code, :is_nil)
      assert {:ok, _text} = FilterText.narrow(nil, :code, :is_not_nil, nil)
      assert {:ok, _text} = FilterText.narrow(nil, :active, :equals, false)
      assert {:ok, _text} = FilterText.narrow(nil, :total, :equals, 0)
    end

    test "keeps the rows with no value of a filter that holds only those" do
      unfinished =
        CustomFilter.to_string!(%CustomFilter{
          uuid: "root",
          operator: "and",
          children: [%CustomFilter{uuid: "a", field_name: "code", operator: "equals", value: ""}]
        })

      {:ok, text} = FilterText.narrow(unfinished, :active, :equals, true)

      assert rows(text) == [{"code", "equals", ""}, {"active", "equals", "true"}]
    end

    test "text that is no filter is an error" do
      assert FilterText.narrow("not a filter", :code, :equals, "A") == {:error, :invalid}
    end

    test "a filter grown past what a list reads is an error" do
      bounds = CustomFilter.bounds()

      {:ok, full} =
        Enum.reduce(1..bounds.rows, {:ok, nil}, fn n, {:ok, text} ->
          FilterText.narrow(text, :number, :not_equals, n)
        end)

      assert FilterText.narrow(full, :number, :not_equals, 0) == {:error, :too_large}
    end
  end

  describe "all/1" do
    property "holds the rows of every filter, in order" do
      check all texts <- StreamData.list_of(kept_text(), max_length: 3), max_runs: 500 do
        case FilterText.all(texts) do
          {:ok, joined} -> assert rows(joined) == Enum.flat_map(texts, &rows/1)
          refused -> assert refused == {:error, :too_large}
        end
      end
    end

    test "the rows of filters that match all of theirs join one filter" do
      {:ok, first} = FilterText.narrow(nil, :code, :starts_with, "A")
      {:ok, second} = FilterText.narrow(nil, :active, :equals, true)
      {:ok, third} = FilterText.narrow(second, :stage, :equals, :live)

      assert {:ok, text} = FilterText.all([first, nil, third])

      assert %CustomFilter{operator: "and", children: [_, _, _]} = CustomFilter.from_string(text)

      assert rows(text) == [
               {"code", "starts_with", "A"},
               {"active", "equals", "true"},
               {"stage", "equals", "live"}
             ]
    end

    test "a row with no value is kept" do
      unfinished =
        CustomFilter.to_string!(%CustomFilter{
          uuid: "root",
          operator: "or",
          children: [%CustomFilter{uuid: "a", field_name: "code", operator: "equals", value: ""}]
        })

      {:ok, complete} = FilterText.narrow(nil, :active, :equals, true)

      assert {:ok, text} = FilterText.all([unfinished, complete])
      assert rows(text) == [{"code", "equals", ""}, {"active", "equals", "true"}]

      assert {:ok, alone} = FilterText.all([unfinished])
      assert rows(alone) == [{"code", "equals", ""}]
    end

    test "one filter alone comes back as it was" do
      {:ok, only} = FilterText.narrow(nil, :code, :starts_with, "A")
      assert FilterText.all([only]) == {:ok, only}
    end

    test "too many rows together are an error" do
      bounds = CustomFilter.bounds()

      {:ok, full} =
        Enum.reduce(1..bounds.rows, {:ok, nil}, fn n, {:ok, text} ->
          FilterText.narrow(text, :number, :not_equals, n)
        end)

      {:ok, one} = FilterText.narrow(nil, :code, :starts_with, "A")
      assert FilterText.all([full, one]) == {:error, :too_large}
    end
  end

  describe "list_path/2" do
    test "keeps the query a path already has" do
      {:ok, text} = FilterText.narrow(nil, :code, :starts_with, "A&B")

      assert %URI{path: "/orders", query: query} =
               "/orders?sort=code" |> FilterText.list_path(text) |> URI.parse()

      assert URI.decode_query(query) == %{"sort" => "code", "custom_filter" => text}
    end
  end
end
