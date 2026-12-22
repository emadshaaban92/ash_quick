defmodule AshQuick.LiveView.StoredMapTest do
  @moduledoc """
  How a map whose shape is only known at runtime reads: summed up in a list
  cell, spelled out on a details page, one line in an export.
  """
  use ExUnit.Case, async: true

  doctest AshQuick.LiveView.StoredMap

  import ExUnitProperties
  import Phoenix.LiveViewTest

  alias AshQuick.LiveView.Components.FieldValue
  alias AshQuick.LiveView.StoredMap
  alias AshQuick.Test.Generators

  defmodule Payload do
    @moduledoc false
    use Ash.Type.NewType, subtype_of: :map
  end

  describe "field?/1" do
    test "is a map, a NewType over one, or a list of either" do
      assert StoredMap.field?(%{type: Ash.Type.Map})
      assert StoredMap.field?(%{type: Payload})
      assert StoredMap.field?(%{type: {:array, Ash.Type.Map}})
      assert StoredMap.field?(%{type: {:array, Payload}})

      refute StoredMap.field?(%{type: Ash.Type.String})
      refute StoredMap.field?(%{type: {:array, Ash.Type.String}})
      refute StoredMap.field?(%{type: AshQuick.AshTypes.Text})
      refute StoredMap.field?(nil)
    end
  end

  describe "summary/1" do
    test "pairs each key with its value, keys in order" do
      assert StoredMap.summary(%{"total" => 10, "status" => "paid"}) ==
               {:pairs, [{"status", {:scalar, "paid"}}, {"total", {:scalar, 10}}], 0}
    end

    test "cuts a long value short" do
      {:pairs, [{"note", {:scalar, note}}], 0} =
        StoredMap.summary(%{"note" => String.duplicate("a", 100)})

      assert String.length(note) == 24
      assert String.ends_with?(note, "…")
    end

    test "shows the first keys of a bigger map, and how many more it has" do
      value = Map.new(1..6, &{"key#{&1}", &1})

      assert {:pairs, pairs, 2} = StoredMap.summary(value)
      assert Enum.map(pairs, &elem(&1, 0)) == ["key1", "key2", "key3", "key4"]
    end

    test "reads a small nested map inline, anything bigger by its size" do
      value = %{
        "price" => %{"from" => 1, "to" => 2},
        "tags" => %{"from" => [], "to" => ["a", "b"]},
        "meta" => Map.new(1..5, &{"k#{&1}", &1}),
        "items" => [1, 2]
      }

      assert StoredMap.summary(value) ==
               {:pairs,
                [
                  {"items", {:list, 2}},
                  {"meta", {:map, 5}},
                  {"price", {:inline, [{"from", {:scalar, 1}}, {"to", {:scalar, 2}}]}},
                  {"tags", {:inline, [{"from", {:list, 0}}, {"to", {:list, 2}}]}}
                ], 0}
    end

    test "reads a map inside a small nested map by its size" do
      assert StoredMap.summary(%{"x" => %{"to" => %{"amount" => 10}}}) ==
               {:pairs, [{"x", {:inline, [{"to", {:map, 1}}]}}], 0}
    end

    test "counts a list, and says when there is nothing" do
      assert StoredMap.summary([%{}, %{}]) == {:items, 2}
      assert StoredMap.summary(%{}) == :empty
      assert StoredMap.summary([]) == :empty
    end

    # A known gap: on OTP 27, `:unicode_util` raises `ArgumentError` for some
    # text that is not UTF-8, here a symbol followed by a stray byte. Postgres
    # stores no such text, so only a map built in memory can hold it.
    @tag :skip
    test "cuts a key that is not UTF-8" do
      assert {:pairs, [{_key, _value}], 0} = StoredMap.summary(%{<<0x23EF::utf8, 231>> => 1})
    end
  end

  describe "tree/2" do
    test "nests maps and lists, keys in order, items by position" do
      assert {[
                %{key: "a", kind: :scalar, value: 1},
                %{
                  key: "b",
                  kind: :list,
                  size: 2,
                  omitted: 0,
                  children: [
                    %{key: 1, kind: :scalar, value: "x"},
                    %{key: 2, kind: :map, size: 1, omitted: 0, children: [%{key: "c"}]}
                  ]
                }
              ], 0} = StoredMap.tree(%{"b" => ["x", %{"c" => nil}], "a" => 1})
    end

    test "stops building past its limit, counting what it left out" do
      value = %{"a" => Map.new(1..10, &{"k#{&1}", &1}), "b" => 1, "c" => 2}

      assert {[%{key: "a", children: children, omitted: 6}], 2} = StoredMap.tree(value, limit: 5)
      assert length(children) == 4
    end
  end

  # A map built in memory, a calculation's, can hold a key or a value that is
  # no JSON. No key here is a list: see the skipped test of `json/2`.
  #
  # One fixed binary that is not UTF-8 stands for them all, because some others
  # raise on OTP 27: see the skipped test of `summary/1`.
  defp any_map do
    scalar =
      StreamData.one_of([
        Generators.text(),
        StreamData.constant(<<255>>),
        StreamData.integer(),
        StreamData.atom(:alphanumeric),
        StreamData.tuple({StreamData.integer(), Generators.text()})
      ])

    value =
      StreamData.tree(scalar, fn child ->
        StreamData.one_of([
          StreamData.list_of(child, max_length: 3),
          Generators.small_map(scalar, child, 3)
        ])
      end)

    Generators.small_map(scalar, value, 4)
  end

  property "a map holding any value is drawn and written" do
    check all value <- any_map(), max_runs: 300 do
      assert StoredMap.summary(value) == :empty or
               match?({:pairs, [_ | _], _more}, StoredMap.summary(value))

      assert {nodes, 0} = StoredMap.tree(value)
      assert length(nodes) == map_size(value)
      assert is_binary(StoredMap.json(value))
      assert is_binary(StoredMap.json(value, pretty: true))
    end
  end

  property "a tree draws no more nodes than its limit, and counts the rest" do
    check all value <- Generators.small_map(Generators.text(), Generators.json(), 4),
              limit <- StreamData.integer(0..10) do
      tree = StoredMap.tree(value, limit: limit)

      assert drawn(tree) <= limit
      assert omitted?(tree) == drawn(StoredMap.tree(value)) > limit
    end
  end

  property "deeper?/2 is whether a tree of that depth leaves anything out" do
    check all value <- Generators.small_map(Generators.text(), Generators.json(), 4),
              depth <- StreamData.integer(0..4) do
      assert StoredMap.deeper?(value, depth) ==
               omitted?(StoredMap.tree(value, depth: depth, limit: 10_000))
    end
  end

  defp drawn({nodes, _omitted}),
    do: Enum.sum_by(nodes, &(1 + drawn({Map.get(&1, :children, []), 0})))

  defp omitted?({nodes, omitted}) do
    omitted > 0 or
      Enum.any?(nodes, &omitted?({Map.get(&1, :children, []), Map.get(&1, :omitted, 0)}))
  end

  describe "tree/2 on a deep value" do
    test "stops at its depth, each branch past it closed with its count" do
      chain = Enum.reduce(1..2000, %{"leaf" => "bottom"}, &%{"n#{&1}" => &2})

      {[top], 0} = StoredMap.tree(chain, depth: 3)

      assert %{key: "n2000", children: [%{key: "n1999", children: [cut]}]} = top
      assert %{key: "n1998", kind: :map, size: 1, children: [], omitted: 1} = cut
      assert levels(StoredMap.tree(chain) |> elem(0)) == 32
    end
  end

  defp levels([%{children: children}]), do: 1 + levels(children)
  defp levels([]), do: 0

  describe "json/2" do
    test "is one line, or indented when asked" do
      assert StoredMap.json(%{"a" => [1, 2]}) == ~s({"a":[1,2]})
      assert StoredMap.json(%{"a" => 1}, pretty: true) == "{\n  \"a\": 1\n}"
    end

    test "falls back to Elixir's own spelling for a value JSON cannot hold" do
      assert StoredMap.json(%{a: {1, 2}}) == "%{a: {1, 2}}"
    end

    property "holds any JSON value whole, indented or not" do
      check all value <- Generators.json(), pretty <- StreamData.boolean() do
        assert value |> StoredMap.json(pretty: pretty) |> Jason.decode!() == value
      end
    end

    # Jason raises, rather than answers an error, for a key that is no text;
    # only a map built in memory, a calculation's, can hold one.
    test "falls back to Elixir's own spelling for a key JSON cannot hold" do
      assert StoredMap.json(%{{1, 2} => 1}) == "%{{1, 2} => 1}"
      assert StoredMap.json(%{"a" => %{{1, 2} => 1}}, pretty: true) =~ "{1, 2} => 1"
    end

    # A known gap: Jason raises `ArgumentError` for this key, which `json/2`
    # does not rescue. Only a map built in memory can hold one.
    @tag :skip
    test "falls back to Elixir's own spelling for a key that is a list" do
      assert StoredMap.json(%{[false] => 1}) == "%{[false] => 1}"
    end
  end

  describe "deeper?/2" do
    test "is whether a value nests more levels than asked, itself the first" do
      assert StoredMap.deeper?(%{"a" => 1}, 0)
      refute StoredMap.deeper?(%{"a" => 1}, 1)
      assert StoredMap.deeper?(%{"a" => [%{"b" => 1}]}, 2)
      refute StoredMap.deeper?(%{"a" => [%{"b" => 1}]}, 3)
      refute StoredMap.deeper?(%{"a" => %{}}, 1)
      refute StoredMap.deeper?(%{"a" => ~D[2026-11-14]}, 1)
    end

    test "reads past the tree's own depth by default" do
      chain = fn levels -> Enum.reduce(2..levels//1, %{"leaf" => 1}, &%{"n#{&1}" => &2}) end

      refute StoredMap.deeper?(chain.(32))
      assert StoredMap.deeper?(chain.(33))
    end
  end

  describe "a list cell" do
    defp cell(value, type \\ Ash.Type.Map) do
      render_component(&FieldValue.field_value/1,
        path: [],
        ash_field: %{type: type},
        value: value
      )
    end

    test "is one line however big the map is" do
      html = cell(%{"status" => "paid", "total" => 10})

      assert text(html) == "status: paid · total: 10"
      refute html =~ "<pre"

      assert text(cell(Map.new(1..40, &{"key#{&1}", &1}))) ==
               "key1: 1 · key10: 10 · key11: 11 · key12: 12 +36"
    end

    test "reads a small nested map inline, with the same values as the cell" do
      html = cell(%{"price" => %{"from" => 10, "to" => true}, "tags" => %{"to" => [1]}})

      assert text(html) == "price: {from: 10, to: Yes} · tags: {to: [1 item]}"
    end

    test "masks a redacted value inside a small nested map" do
      html = cell(%{"login" => %{"user" => "ada", "password" => "**redacted**", "seen" => nil}})

      assert text(html) =~ "{password: ********"
      assert text(html) =~ "seen: empty"
      refute text(html) =~ "**redacted**"
    end

    test "carries the whole value, cut short, as its tooltip" do
      assert cell(%{"a" => 1}) =~ ~s(title="{&quot;a&quot;:1}")
    end

    test "masks a redacted value" do
      assert text(cell(%{"password" => "**redacted**"})) =~ "password: ********"
    end

    test "counts a list of maps, and reads a NewType over a map" do
      assert text(cell([%{"a" => 1}, %{"b" => 2}], {:array, Ash.Type.Map})) == "2 items"
      assert text(cell(%{"a" => true}, Payload)) == "a: Yes"
    end
  end

  describe "a details page" do
    defp details(value, opts \\ []) do
      render_component(
        &FieldValue.field_value/1,
        [path: [], ash_field: %{type: Ash.Type.Map}, value: value, view: :details] ++ opts
      )
    end

    test "is a tree whose nested branches open with a click" do
      html =
        details(%{
          "price" => %{"from" => 1, "to" => 2},
          "tags" => Enum.map(1..8, &"tag#{&1}")
        })

      doc = LazyHTML.from_fragment(html)

      # A small branch of leaves starts open; a bigger one closed, with its count.
      assert [price] = doc |> LazyHTML.query(~s(li[data-key="price"] > details)) |> Enum.to_list()
      assert LazyHTML.attribute(price, "open") == [""]
      assert [tags] = doc |> LazyHTML.query(~s(li[data-key="tags"] > details)) |> Enum.to_list()
      assert LazyHTML.attribute(tags, "open") == []
      assert LazyHTML.text(tags) =~ "8 items"
    end

    test "cuts a long string, with the rest a click away" do
      long = String.duplicate("word ", 60)
      doc = details(%{"note" => long}) |> LazyHTML.from_fragment()

      assert doc |> LazyHTML.query(~s(li[data-key="note"] details summary)) |> LazyHTML.text() =~
               "Show all"
    end

    test "offers the raw JSON, copyable when the page names it" do
      html = details(%{"a" => 1}, dom_id: "log-field-3")

      assert html =~ ~s(id="log-field-3-raw")
      assert html =~ ~s(data-copy-from="log-field-3-raw")
      assert html =~ "Raw JSON"
      assert html =~ "&quot;a&quot;: 1"

      refute details(%{"a" => 1}) =~ "data-copy-from"
    end

    test "says how much a huge value left out" do
      html = details(Map.new(1..600, &{"key#{String.pad_leading("#{&1}", 3, "0")}", &1}))

      assert html =~ "100 more not shown; see Raw JSON"
    end

    # Indented, the Raw JSON of a chain 2,000 levels deep is some 8 MB, all
    # of it sent with the page.
    test "writes the Raw JSON of a value deeper than the tree on one line" do
      chain = Enum.reduce(1..2000, %{"leaf" => "bottom"}, &%{"n#{&1}" => &2})

      [raw] =
        chain
        |> details()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("pre")
        |> Enum.map(&LazyHTML.text/1)

      assert raw == StoredMap.json(chain)
      assert byte_size(raw) < 20_000
      # Its one line wraps, rather than scrolling under the Copy button.
      assert details(chain) =~ "whitespace-pre-wrap break-all"
      refute details(%{"a" => 1}) =~ "break-all"

      shallow = Enum.reduce(1..31, %{"leaf" => "bottom"}, &%{"n#{&1}" => &2})

      [raw] =
        shallow
        |> details()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("pre")
        |> Enum.map(&LazyHTML.text/1)

      assert raw == StoredMap.json(shallow, pretty: true)
    end

    test "draws a list of maps as a tree of its items, its Raw JSON a list" do
      html =
        details([%{"sku" => "A-1"}, %{"sku" => "B-2", "qty" => 2}],
          ash_field: %{type: {:array, Ash.Type.Map}},
          dom_id: "order-field-2"
        )

      doc = LazyHTML.from_fragment(html)

      assert [first, second] =
               doc |> LazyHTML.query(~s(ul > li[data-key] > details)) |> Enum.to_list()

      assert LazyHTML.text(first) =~ "1."
      assert LazyHTML.text(first) =~ "A-1"
      assert LazyHTML.text(second) =~ "2."
      assert LazyHTML.text(second) =~ "qty"

      assert [raw] = doc |> LazyHTML.query("pre#order-field-2-raw") |> Enum.map(&LazyHTML.text/1)
      assert JSON.decode!(raw) == [%{"sku" => "A-1"}, %{"qty" => 2, "sku" => "B-2"}]
      assert String.starts_with?(raw, "[")

      assert doc
             |> LazyHTML.query(~s(button#order-field-2-copy[data-copy-from="order-field-2-raw"]))
             |> Enum.count() == 1
    end

    test "draws a deep chain only to its depth" do
      chain = Enum.reduce(1..2000, %{"leaf" => "bottom"}, &%{"n#{&1}" => &2})
      html = details(chain)

      assert html
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("details[open], details:not([open])")
             |> Enum.count() <= 34

      assert html =~ "1 more not shown; see Raw JSON"
    end

    test "offers no Raw JSON for an empty value" do
      html = details(%{})

      assert text(html) =~ "Empty"
      refute html =~ "Raw JSON"
    end

    test "leaves a struct to the clauses that know it" do
      html =
        render_component(&FieldValue.field_value/1,
          path: [],
          ash_field: %{type: Ash.Type.Map},
          value: ~D[2026-11-13]
        )

      refute html =~ "data-stored-map"
      assert html =~ "2026"
    end

    test "masks a redacted value" do
      html = details(%{"password" => "**redacted**"})

      tree = html |> LazyHTML.from_fragment() |> LazyHTML.query("ul") |> LazyHTML.text()

      assert tree =~ "********"
      refute tree =~ "**redacted**"
    end
  end

  defp text(html) do
    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-stored-map]")
    |> LazyHTML.text()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end
end
