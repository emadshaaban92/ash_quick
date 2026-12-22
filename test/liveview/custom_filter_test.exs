defmodule AshQuick.LiveView.CustomFilterTest do
  use ExUnit.Case, async: true

  import ExUnitProperties

  alias AshQuick.LiveView.Components.FilterForm
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.FilterField
  alias AshQuick.Test.Generators

  defp row(field), do: CustomFilter.new_leaf(%{field_name: field, operator: "equals"})

  # The fields a row names, by name, as `CustomFilter.fields_by_name/2` gives
  # them: only a field's type is read.
  defp typed(types) do
    Map.new(types, fn {name, type} ->
      {name, %FilterField{name: name, spec: nil, field: %{type: type}, resource: nil}}
    end)
  end

  defp group(children),
    do: %CustomFilter{uuid: Ash.UUID.generate(), operator: "and", children: children}

  describe "visible/4" do
    alias AshQuick.Test.Exposure.Payslip

    @actor %{id: "8d3c5f0e-2a7b-4c1d-9e6f-0b1a2c3d4e5f"}

    # `amount` is hidden from everyone, whichever record it is read from.
    test "leaves out a field hidden on every record the read reads" do
      action = Ash.Resource.Info.action(Payslip, :index)
      fields = CustomFilter.filterable_fields(Payslip)

      assert :amount in Enum.map(fields, & &1.spec)
      refute :amount in (fields |> CustomFilter.visible(action, @actor) |> Enum.map(& &1.spec))
    end

    # As a form drawn with no action given asks.
    test "leaves every field in with no read to ask" do
      fields = CustomFilter.filterable_fields(Payslip)

      assert CustomFilter.visible(fields, nil, @actor) == fields
      assert CustomFilter.visible(fields, nil, @actor, filter_is: false) == fields
    end
  end

  describe "filterable_fields/2" do
    alias AshQuick.Test.Filter.Ledger

    defp offered(resource, names \\ nil),
      do: resource |> CustomFilter.filterable_fields(names) |> Enum.map(& &1.spec)

    # Ash refuses it under an `or` or a `not`, or named twice, and a row of
    # the form can be any of those.
    test "leave out a field Ash filters by simple equality only" do
      refute :reference in offered(Ledger)
      refute :reference in offered(Ledger, [:name, :reference])
      refute CustomFilter.filterable_field?(Ledger, :reference)
    end

    test "leave out a field that is not filterable" do
      refute :note in offered(Ledger)
    end

    # On a data layer that filters in SQL, the read would raise.
    test "leave out a calculation computed in Elixir only" do
      refute :shouted in offered(Ledger)
      refute CustomFilter.filterable_field?(Ledger, :shouted)
    end

    # Shown masked, and a filter would give it back: rows that start with
    # "4", then "43", and so on.
    test "leave out a sensitive field, of the resource or through a relationship" do
      alias AshQuick.Test.Filter.Posting

      refute :pin in offered(Ledger)
      refute :pin in offered(Ledger, [:name, :pin])
      refute CustomFilter.filterable_field?(Ledger, :pin)
      refute CustomFilter.filterable_field?(Posting, {:ledger, :pin})
      assert offered(Posting, ledger: :name, ledger: :pin) == [{:ledger, :name}]
    end

    # Asked at a key path as SQL/JSON, which only Postgres reads.
    test "leave out a map outside AshPostgres" do
      refute :extra in offered(Ledger)
      refute CustomFilter.filterable_field?(Ledger, :extra)
    end

    test "keep an expression calculation and the plain fields" do
      assert offered(Ledger) == [:id, :name, :whispered]
    end

    # `:defaults` stands for the fields offered unsaid, in their order, so a
    # list adds a related field without copying them out.
    test "offer the fields offered unsaid where `:defaults` is named" do
      alias AshQuick.Test.Filter.Posting

      assert offered(Posting, [:defaults, ledger: :name]) == [:id, :memo, {:ledger, :name}]
      assert offered(Posting, [{:ledger, :name}, :defaults]) == [{:ledger, :name}, :id, :memo]
      assert offered(Ledger, [:defaults]) == offered(Ledger)
    end

    # The marker is always the marker: a field named `defaults` is offered
    # through it, beside the other defaults, and cannot be named alone.
    test "read `:defaults` as the marker on a resource with a field of that name" do
      alias AshQuick.Test.Filter.Preset

      assert offered(Preset) == [:id, :name, :defaults]
      assert offered(Preset, [:defaults]) == [:id, :name, :defaults]
      assert offered(Preset, [:name, :defaults]) == [:name, :id, :defaults]
    end

    test "offer a field named beside `:defaults` once, where it is named first" do
      alias AshQuick.Test.Filter.Posting

      assert offered(Posting, [:memo, :defaults, :id]) == [:memo, :id]
      assert offered(Posting, [:defaults, :defaults]) == [:id, :memo]
    end
  end

  describe "a field typed with a NewType" do
    alias AshQuick.Test.Filter.Typed

    defp typed_field(name),
      do: Typed |> CustomFilter.filterable_fields() |> Enum.find(&(&1.spec == name))

    # Each is offered as the type it is built on, through as many NewTypes
    # as it takes, with the constraints the two give it together.
    test "is offered as the type it is built on" do
      assert Typed |> CustomFilter.filterable_fields() |> Enum.map(& &1.spec) ==
               [:id, :body, :stage, :count]

      assert typed_field(:body).field.type == Ash.Type.String
      assert typed_field(:count).field.type == Ash.Type.Integer
      assert typed_field(:count).field.constraints[:min] == 0
      assert typed_field(:stage).field.type == Ash.Type.Atom
    end

    test "compares by what its type built on offers" do
      assert "contains" in FilterForm.offered_operators(typed_field(:body).field)
      assert "gt" in FilterForm.offered_operators(typed_field(:count).field)
      # A fixed set of values, picked rather than typed.
      assert "in" in FilterForm.offered_operators(typed_field(:stage).field)
    end

    test "casts a value as its type would" do
      assert {:ok, 3} = CustomFilter.cast_row_value(typed_field(:count).field, "equals", "3")
      assert {:error, _} = CustomFilter.cast_row_value(typed_field(:count).field, "equals", "x")
    end
  end

  describe "bounds" do
    defp rows(count), do: for(i <- 1..count, do: %CustomFilter{row("code") | value: "v#{i}"})

    defp nested(0), do: row("code")
    defp nested(depth), do: group([nested(depth - 1)])

    defp decoded(filter), do: filter |> CustomFilter.to_string!() |> CustomFilter.decode()

    test "reads a filter up to each bound" do
      %{rows: rows, depth: depth, values: values} = CustomFilter.bounds()

      assert {:ok, _} = decoded(group(rows(rows)))
      assert {:ok, _} = decoded(nested(depth))

      assert {:ok, _} =
               decoded(
                 group([
                   %CustomFilter{
                     row("code")
                     | operator: "in",
                       value: Enum.map(1..values, &"#{&1}")
                   }
                 ])
               )
    end

    test "refuses one past any bound as too large" do
      %{rows: rows, depth: depth, values: values} = CustomFilter.bounds()

      assert decoded(group(rows(rows + 1))) == :too_large
      assert decoded(nested(depth + 1)) == :too_large

      assert decoded(
               group([
                 %CustomFilter{row("code") | operator: "in", value: Enum.map(0..values, &"#{&1}")}
               ])
             ) ==
               :too_large

      long = group([%CustomFilter{row("code") | value: String.duplicate("x", 7_000)}])
      assert decoded(long) == :too_large
      assert CustomFilter.from_string(CustomFilter.to_string!(long)) == nil
    end

    # Never decoded, so text past the bound costs nothing to refuse.
    test "refuses text past the bound before decoding it" do
      %{encoded_bytes: bytes} = CustomFilter.bounds()
      assert CustomFilter.decode(String.duplicate("A", bytes + 4)) == :too_large
    end

    test "tells text that is no filter from one too large" do
      assert CustomFilter.decode("not base64!") == :error
      assert CustomFilter.decode(Base.encode64("[1]")) == :error
    end
  end

  describe "decode/1" do
    property "reads back what to_string!/1 wrote, or refuses it past the bounds" do
      check all filter <- Generators.filter(), max_runs: 500 do
        if CustomFilter.within_bounds?(filter) do
          assert {:ok, read} = decoded(filter)
          assert without_uuids(read) == without_uuids(filter)
        else
          assert decoded(filter) == :too_large
        end
      end
    end

    property "answers any text at all" do
      check all text <- StreamData.one_of([StreamData.binary(), Generators.text()]),
                max_runs: 1_000 do
        assert_answered(text)
        assert_answered(Base.encode64(text))
      end
    end

    property "answers any JSON, giving only a filter the form can draw" do
      check all json <- StreamData.one_of([Generators.forged_filter(), Generators.json()]),
                max_runs: 1_000 do
        json |> JSON.encode!() |> Base.encode64() |> assert_answered()
      end
    end

    # What Ash's filter input would read as an operator, a field or a
    # relationship to filter through if a forged row reached it.
    property "a forged filter reaches no field but those offered" do
      fields = typed(%{"code" => Ash.Type.String, "count" => Ash.Type.Integer})

      check all json <- Generators.forged_filter(), max_runs: 1_000 do
        with {:ok, filter} <- json |> JSON.encode!() |> Base.encode64() |> CustomFilter.decode() do
          built = CustomFilter.build_ash_filter(filter, fields: fields, timezone: "Etc/UTC")
          assert Enum.uniq(fields_reached(built)) -- Map.keys(fields) == []
        end
      end
    end

    defp assert_answered(text) do
      case CustomFilter.decode(text) do
        {:ok, filter} ->
          assert %CustomFilter{operator: operator, children: children} = filter
          assert operator in ~w(and or)
          assert Enum.all?(children, &match?(%CustomFilter{uuid: <<_::binary-size(36)>>}, &1))
          assert CustomFilter.within_bounds?(filter)

        refused ->
          assert refused in [:error, :too_large]
      end
    end

    defp without_uuids(%CustomFilter{children: children} = filter) do
      %CustomFilter{
        filter
        | uuid: nil,
          children: children && Enum.map(children, &without_uuids/1)
      }
    end

    # The fields a filter input compares, each a name over a map of predicates.
    defp fields_reached(nil), do: []

    defp fields_reached(%{} = input) do
      Enum.flat_map(input, fn
        {joined, inputs} when joined in ~w(and or) -> Enum.flat_map(inputs, &fields_reached/1)
        {"not", input} -> fields_reached(input)
        {field, _predicates} -> [field]
      end)
    end
  end

  describe "applied_only/1" do
    property "filters by what the whole filter does, and leaves no row without a value" do
      check all filter <- Generators.filter(), max_runs: 500 do
        applied = CustomFilter.applied_only(filter)

        assert build(applied) == build(filter)
        refute applied && CustomFilter.unapplied_rows?(applied)
      end
    end

    defp build(nil), do: build(group([]))

    # Inspected, because an expression holds a function's own fresh reference.
    defp build(filter),
      do:
        filter |> CustomFilter.build_ash_filter(timezone: "Etc/UTC") |> inspect(limit: :infinity)

    test "leaves out the rows without a value, and groups left with none" do
      kept = %CustomFilter{row("code") | value: "x"}
      empty = %CustomFilter{row("code") | operator: "is_nil"}

      filter = group([row("code"), kept, group([row("name")]), group([row("name"), empty])])

      assert %CustomFilter{children: [^kept, %CustomFilter{children: [^empty]}]} =
               CustomFilter.applied_only(filter)
    end

    test "is nil when no row filters by anything" do
      assert CustomFilter.applied_only(group([row("code"), group([row("name")])])) == nil
      assert CustomFilter.applied_only(group([])) == nil
    end
  end

  describe "reject_fields/2" do
    test "drops the rows naming a field, in nested groups too" do
      filter = group([row("salary"), row("code"), group([row("salary"), row("name")])])

      kept = CustomFilter.reject_fields(filter, ["salary"])

      assert [%{field_name: "code"}, %{children: [%{field_name: "name"}]}] = kept.children
      assert CustomFilter.field_names(kept) == ["code", "name"]
    end

    test "leaves no filter when the root is itself such a row" do
      assert CustomFilter.reject_fields(row("salary"), ["salary"]) == nil

      assert %CustomFilter{field_name: "code"} =
               CustomFilter.reject_fields(row("code"), ["salary"])
    end

    test "builds nothing from a group left empty" do
      kept = CustomFilter.reject_fields(group([row("salary")]), ["salary"])

      assert CustomFilter.build_ash_filter(kept) == nil
    end
  end

  test "Starts With is Ash's own predicate, with the value as typed" do
    filter = %CustomFilter{row("name") | operator: "starts_with", value: "50%_"}

    assert CustomFilter.build_ash_filter(filter) == %{"name" => %{"string_starts_with" => "50%_"}}
  end

  describe "build_ash_filter/2" do
    test "Ends With is Ash's own predicate, with the value as typed" do
      filter = %CustomFilter{row("name") | operator: "ends_with", value: "50%_"}

      assert CustomFilter.build_ash_filter(filter) == %{"name" => %{"string_ends_with" => "50%_"}}
    end

    test "Not Contains is Contains under `not`" do
      filter = %CustomFilter{row("name") | operator: "not_contains", value: "x"}

      assert CustomFilter.build_ash_filter(filter) == %{
               "not" => %{"name" => %{"contains" => "x"}}
             }
    end

    test "Is Empty and Is Not Empty take no value" do
      for {operator, is_nil?} <- [{"is_nil", true}, {"is_not_nil", false}] do
        filter = %CustomFilter{row("note") | operator: operator, value: ""}

        assert CustomFilter.applied?(filter)
        assert CustomFilter.build_ash_filter(filter) == %{"note" => %{"is_nil" => is_nil?}}
      end
    end

    # A string kept as typed can hold `""`, which reads as blank in the list.
    test "Is Empty on a string also keeps a blank one" do
      fields = typed(%{"note" => Ash.Type.String, "salary" => Ash.Type.Integer})
      empty = %CustomFilter{row("note") | operator: "is_nil"}
      not_empty = %CustomFilter{row("note") | operator: "is_not_nil"}

      assert CustomFilter.build_ash_filter(empty, fields: fields) == %{
               "or" => [%{"note" => %{"is_nil" => true}}, %{"note" => %{"eq" => ""}}]
             }

      assert CustomFilter.build_ash_filter(not_empty, fields: fields) == %{
               "and" => [%{"note" => %{"is_nil" => false}}, %{"note" => %{"not_eq" => ""}}]
             }

      # A type built on a string holds one too.
      text = typed(%{"body" => AshQuick.AshTypes.Text})
      body = %CustomFilter{row("body") | operator: "is_nil"}

      assert CustomFilter.build_ash_filter(body, fields: text) == %{
               "or" => [%{"body" => %{"is_nil" => true}}, %{"body" => %{"eq" => ""}}]
             }

      salary = %CustomFilter{row("salary") | operator: "is_nil"}

      assert CustomFilter.build_ash_filter(salary, fields: fields) ==
               %{"salary" => %{"is_nil" => true}}
    end

    test "Any Of keeps the values picked, and filters by nothing without one" do
      filter = %CustomFilter{row("stage") | operator: "in", value: ["draft", "", "live"]}
      assert CustomFilter.build_ash_filter(filter) == %{"stage" => %{"in" => ["draft", "live"]}}

      # A link can hand it one value rather than a list.
      filter = %CustomFilter{row("stage") | operator: "in", value: "draft"}
      assert CustomFilter.build_ash_filter(filter) == %{"stage" => %{"in" => ["draft"]}}

      filter = %CustomFilter{row("stage") | operator: "in", value: []}
      refute CustomFilter.applied?(filter)
      assert CustomFilter.build_ash_filter(filter) == nil
    end

    test "None Of leaves out the values picked, and filters by nothing without one" do
      filter = %CustomFilter{row("stage") | operator: "not_in", value: ["draft", "", "live"]}

      assert CustomFilter.build_ash_filter(filter) ==
               %{"not" => %{"stage" => %{"in" => ["draft", "live"]}}}

      filter = %CustomFilter{row("stage") | operator: "not_in", value: []}
      refute CustomFilter.applied?(filter)
      assert CustomFilter.build_ash_filter(filter) == nil
    end

    test "Has Any Of asks whether a list holds a value picked" do
      filter = %CustomFilter{row("tags") | operator: "has_any", value: ["sale", "", "new"]}

      assert CustomFilter.build_ash_filter(filter) ==
               %{"tags" => %{"intersects" => ["sale", "new"]}}

      filter = %CustomFilter{row("tags") | operator: "has_any", value: "sale"}
      assert CustomFilter.build_ash_filter(filter) == %{"tags" => %{"intersects" => ["sale"]}}

      filter = %CustomFilter{row("tags") | operator: "has_any", value: []}
      refute CustomFilter.applied?(filter)
      assert CustomFilter.build_ash_filter(filter) == nil
    end

    # A list with nothing in it reads as empty in the list, as `nil` does.
    test "Is Empty on a list also keeps one holding nothing" do
      fields = typed(%{"tags" => {:array, Ash.Type.Atom}})
      empty = %CustomFilter{row("tags") | operator: "is_nil"}
      not_empty = %CustomFilter{row("tags") | operator: "is_not_nil"}

      assert CustomFilter.build_ash_filter(empty, fields: fields) == %{
               "or" => [%{"tags" => %{"is_nil" => true}}, %{"tags" => %{"eq" => []}}]
             }

      assert CustomFilter.build_ash_filter(not_empty, fields: fields) == %{
               "and" => [%{"tags" => %{"is_nil" => false}}, %{"tags" => %{"not_eq" => []}}]
             }
    end

    # Inside `exists`, where Ash applies the related resource's read policies
    # to the related record alone.
    test "asks of a field through a relationship inside exists" do
      filter = %CustomFilter{row("owner.name") | operator: "starts_with", value: "Ad"}

      assert CustomFilter.build_ash_filter(filter) ==
               Ash.Query.Exists.new([:owner], %{"name" => %{"string_starts_with" => "Ad"}})

      filter = %CustomFilter{row("owner.name") | operator: "not_contains", value: "x"}

      assert CustomFilter.build_ash_filter(filter) ==
               Ash.Query.Exists.new([:owner], %{"not" => %{"name" => %{"contains" => "x"}}})

      filter = %CustomFilter{row("owner.tier") | operator: "in", value: ["gold"]}

      assert CustomFilter.build_ash_filter(filter) ==
               Ash.Query.Exists.new([:owner], %{"tier" => %{"in" => ["gold"]}})
    end

    # A row with no owner, or one its reader may not read, has an empty
    # owner's name, as the list shows it.
    test "Is Empty through a relationship is no related record holding a value" do
      fields = typed(%{"owner.name" => Ash.Type.String})
      filled = %{"and" => [%{"name" => %{"is_nil" => false}}, %{"name" => %{"not_eq" => ""}}]}
      empty = %CustomFilter{row("owner.name") | operator: "is_nil"}
      not_empty = %CustomFilter{row("owner.name") | operator: "is_not_nil"}

      assert CustomFilter.build_ash_filter(empty, fields: fields) ==
               %{"not" => Ash.Query.Exists.new([:owner], filled)}

      assert CustomFilter.build_ash_filter(not_empty, fields: fields) ==
               Ash.Query.Exists.new([:owner], filled)
    end

    # A link can carry any JSON, and Ash's filter input reads a name where an
    # operator goes as an operator, a field or a relationship. `brand` with
    # `name` as its operator and a map as its value would read as `%{"brand" =>
    # %{"name" => %{"contains" => "x"}}}`.
    test "a row is read only by an operator the form offers, with one value or a list" do
      for {operator, value} <- [
            {"name", %{"contains" => "x"}},
            {"eq", "x"},
            {"equals", %{"contains" => "x"}},
            {"equals", ["x", "y"]},
            {"in", [%{"contains" => "x"}]},
            {"in", [["x"]]}
          ] do
        filter = %CustomFilter{row("brand") | operator: operator, value: value}

        assert CustomFilter.build_ash_filter(filter) == nil
        refute CustomFilter.readable?(filter)
      end

      assert CustomFilter.build_ash_filter(%CustomFilter{row("name") | value: "x"}) ==
               %{"name" => %{"equals" => "x"}}
    end

    # The allow-list must match what `FilterForm` offers. An operator only the
    # form has would be applied, written to the URL and dropped on the next
    # read. An operator only the list has could be reached by a link but not
    # shown by the form. A `Money` gets equality and comparisons, like a number.
    # The package has no AshMoney to build one with.
    #
    # A map, offered on Postgres only, is asked at a key path, so its rows hold
    # one.
    test "reads every operator the form offers, and only those" do
      enum = %{type: Ash.Type.Atom, constraints: [one_of: [:a, :b]]}
      enums = %{type: {:array, Ash.Type.Atom}, constraints: [items: [one_of: [:a, :b]]]}
      map = %{type: Ash.Type.Map, constraints: []}

      fields =
        [enum, enums] ++
          Enum.map(CustomFilter.offered_types(), &%{type: &1, constraints: []})

      offered = fields |> Enum.flat_map(&FilterForm.offered_operators/1) |> Enum.uniq()

      for operator <- offered do
        value = if CustomFilter.value_shape(operator) == :list, do: ["x"], else: "x"
        assert CustomFilter.readable?(%CustomFilter{row("f") | operator: operator, value: value})
      end

      for operator <- FilterForm.offered_operators(map) do
        assert CustomFilter.readable?(%CustomFilter{
                 row("f")
                 | operator: operator,
                   value: "x",
                   path: ["k"]
               })
      end

      offered = Enum.uniq(offered ++ FilterForm.offered_operators(map))

      assert Enum.sort(offered) == Enum.sort(CustomFilter.operators())
    end

    test "a group is read only when it joins its rows by `and` or `or`" do
      leaf = %CustomFilter{row("name") | value: "x"}

      for operator <- ["brand", "not", nil] do
        assert CustomFilter.build_ash_filter(%CustomFilter{group([leaf]) | operator: operator}) ==
                 nil
      end

      assert CustomFilter.build_ash_filter(%CustomFilter{group([leaf]) | operator: "or"}) ==
               %{"or" => [%{"name" => %{"equals" => "x"}}]}
    end

    test "with `:fields`, a row on any other field filters by nothing" do
      fields = typed(%{"name" => Ash.Type.String})
      name = %CustomFilter{row("name") | value: "x"}
      brand = %CustomFilter{row("brand") | value: "x"}

      assert CustomFilter.build_ash_filter(group([name, brand]), fields: fields) ==
               %{"and" => [%{"name" => %{"equals" => "x"}}]}
    end

    test "On Day is the day's instants in the zone given" do
      filter = %CustomFilter{row("stamped_at") | operator: "on", value: "2026-10-22"}

      assert CustomFilter.build_ash_filter(filter, timezone: "Etc/UTC") == %{
               "stamped_at" => %{"gte" => "2026-10-22T00:00:00Z", "lt" => "2026-10-23T00:00:00Z"}
             }
    end
  end

  describe "cast_row_value/4" do
    @stamp %{type: Ash.Type.UtcDatetimeUsec, constraints: []}

    test "reads On Day's value as a date" do
      assert CustomFilter.cast_row_value(@stamp, "on", "2026-10-22", "Etc/UTC") ==
               {:ok, ~D[2026-10-22]}

      assert {:error, _} = CustomFilter.cast_row_value(@stamp, "on", "2026-13-45", "Etc/UTC")
    end

    # As `build_ash_filter/2` reads it: a datetime is no date, though Ecto's
    # date cast would drop its time.
    test "refuses a datetime as On Day's value" do
      assert {:error, _} =
               CustomFilter.cast_row_value(@stamp, "on", "2026-10-22T10:00:00", "Etc/UTC")
    end

    # Each value is one item of the list, cast as Ash casts a filter's: an
    # atom's is left the string it was picked as.
    test "reads Has Any Of's values as items of the list" do
      tags = %{type: {:array, Ash.Type.Atom}, constraints: [items: [one_of: [:new, :sale]]]}

      assert CustomFilter.cast_row_value(tags, "has_any", ["sale", "", "new"]) ==
               {:ok, ["sale", "new"]}

      counts = %{type: {:array, Ash.Type.Integer}, constraints: []}
      assert CustomFilter.cast_row_value(counts, "has_any", ["1", "2"]) == {:ok, [1, 2]}
      assert {:error, _} = CustomFilter.cast_row_value(counts, "has_any", ["1", "x"])
    end

    # Read in a zone the time zone database cannot load, the date names no
    # instants, and the read would refuse the whole filter.
    test "refuses On Day's date in a zone that cannot be loaded" do
      assert CustomFilter.cast_row_value(@stamp, "on", "2026-10-22", "Nowhere/Zone") ==
               {:error, "is invalid"}
    end
  end

  test "reject_rows/2 drops the rows it is asked to, and answers nil for none" do
    filter = group([row("note"), %CustomFilter{row("memo") | operator: "is_nil"}])

    kept = CustomFilter.reject_rows(filter, &(&1.operator == "is_nil"))

    assert [%{field_name: "note"}] = kept.children
    assert CustomFilter.reject_rows(nil, fn _ -> true end) == nil
  end

  # Compared as written, a timestamp would cast a bare date as its midnight
  # UTC, and a datetime string as that instant, and the read would accept it.
  test "On Day filters by nothing with a value that is no day" do
    for value <- ["2026-10-22T10:00:00", "2026-13-45", 20_261_022] do
      filter = %CustomFilter{row("stamped_at") | operator: "on", value: value}

      assert CustomFilter.build_ash_filter(filter, timezone: "Etc/UTC") == nil
    end

    filter = %CustomFilter{row("stamped_at") | operator: "on", value: "2026-10-22"}
    assert CustomFilter.build_ash_filter(filter, timezone: "Nowhere/Zone") == nil
  end

  describe "reshape_value/3" do
    test "keeps a value its new operator takes the same way" do
      assert CustomFilter.reshape_value("a", "equals", "contains") == "a"
      assert CustomFilter.reshape_value(["a"], "in", "in") == ["a"]
    end

    test "moves one value in and out of a list" do
      assert CustomFilter.reshape_value("a", "equals", "in") == ["a"]
      assert CustomFilter.reshape_value("", "equals", "in") == []
      assert CustomFilter.reshape_value(["", "b", "c"], "in", "equals") == "b"
      assert CustomFilter.reshape_value([], "in", "equals") == ""
    end

    # An instant is no date, and Is Empty compares with nothing.
    test "drops a value its new operator cannot read" do
      assert CustomFilter.reshape_value("2026-10-22T10:00:00Z", "gt", "on") == ""
      assert CustomFilter.reshape_value("2026-10-22", "on", "gt") == ""
      assert CustomFilter.reshape_value("a", "equals", "is_nil") == ""
      assert CustomFilter.reshape_value("", "is_nil", "in") == []
    end
  end

  test "values/1 names each of a list's values" do
    filter = group([%CustomFilter{row("stage") | operator: "in", value: ["a", 2]}])

    assert CustomFilter.values(filter) == ["a", "2"]
  end

  describe "a row on a map" do
    alias AshQuick.LiveView.MapFilter

    defp map_row(path, operator, value \\ "x"),
      do: %CustomFilter{row("changes") | path: path, operator: operator, value: value}

    test "keeps its key path through the URL" do
      filter = group([map_row(["price", "to"], "gt", "10")])

      assert [%CustomFilter{path: ["price", "to"], operator: "gt", value: "10"}] =
               filter
               |> CustomFilter.to_string!()
               |> CustomFilter.from_string()
               |> Map.get(:children)
    end

    # A link writes no `path` or `children` that a node does not hold, so a row
    # on any other field is as short as possible. Read back, each is `nil`
    # again.
    test "writes no empty path or children into the URL" do
      filter = group([%CustomFilter{row("code") | operator: "equals", value: "x"}])

      json = filter |> CustomFilter.to_string!() |> Base.decode64!()

      assert JSON.decode!(json) == %{
               "operator" => "and",
               "field_name" => nil,
               "value" => nil,
               "children" => [%{"operator" => "equals", "field_name" => "code", "value" => "x"}]
             }

      assert [%CustomFilter{path: nil, children: nil, field_name: "code"}] =
               json |> :base64.encode() |> CustomFilter.from_string() |> Map.get(:children)

      assert JSON.decode!(JSON.encode!(map_row([], "contains")))["path"] == []
    end

    test "is read only with keys for a path and an operator a map row offers" do
      assert CustomFilter.readable?(map_row([], "contains"))
      assert CustomFilter.readable?(map_row(["k"], "has_key", nil))
      refute CustomFilter.readable?(map_row([], "has_key", nil))
      refute CustomFilter.readable?(map_row(["k"], "in", ["x"]))
      refute CustomFilter.readable?(map_row(["k"], "is_nil", nil))
      refute CustomFilter.readable?(map_row(["k"], "equals", ["x"]))
      # A key the form, typing keys with dots and trimming them, could not
      # write back as it is.
      refute CustomFilter.readable?(map_row(["a.b"], "equals"))
      refute CustomFilter.readable?(map_row([" a"], "equals"))
      refute CustomFilter.readable?(map_row([""], "equals"))
      # And a row on any other field never asks whether a key is there.
      refute CustomFilter.readable?(%CustomFilter{row("code") | operator: "has_key"})
    end

    test "reads a key path typed with dots" do
      assert MapFilter.parse_path(" price . to ") == ["price", "to"]
      assert MapFilter.parse_path("price..to.") == ["price", "to"]
      assert MapFilter.parse_path("") == []
      assert MapFilter.path_text(["price", "to"]) == "price.to"
    end

    property "a key path reads back from the text the form shows it as" do
      check all path <- Generators.key_path() do
        assert path |> MapFilter.path_text() |> MapFilter.parse_path() == path
      end
    end

    property "any text typed as a key path is one a row can be read with" do
      check all text <- Generators.text() do
        assert CustomFilter.readable?(map_row(MapFilter.parse_path(text), "equals"))
      end
    end

    # Under a generic plan, a bare cast of the bound path is evaluated once per
    # row; a scalar subselect is evaluated once.
    test "casts its key path once, in a subselect" do
      for operator <- ["equals", "not_equals"] do
        built = MapFilter.build(:changes, ["k"], operator, "x")
        assert inspect(built, limit: :infinity) =~ "(select (?::text)::jsonpath)"
        refute inspect(built, limit: :infinity) =~ ~r/\? \(\?::text\)::jsonpath/
      end
    end

    test "builds no filter from a row with nothing to compare" do
      assert MapFilter.build(:changes, ["k"], "equals", "  ") == nil
      assert MapFilter.build(:changes, [], "has_key", nil) == nil
    end
  end
end
