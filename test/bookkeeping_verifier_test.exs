defmodule AshQuick.BookkeepingVerifierTest do
  @moduledoc """
  What the bookkeeping transformer generates, what it refuses to touch, and what
  the verifier will not let compile.

  The two halves are one mechanism. The transformer is add-if-absent, so a
  resource's own declaration always wins and the generated form only fills a
  gap; the verifier is what stops the gap being filled *wrongly* — a field
  claimed that is not there, one that is there and disclaimed, or a timestamp
  that is not `always_select?`.

  The disclaimed direction is the one with teeth: a resource that *has*
  `updated_by` but declares it absent drops the column out of
  `AshQuick.Config.versioning_ignored_attributes/1`, and its optimistic lock
  starts bumping `version` on writes that used to be no-ops. Nothing observable
  fails; the counter just climbs.

  Each probe is compiled through `AshQuick.Test.VerifierErrors`, which says how
  a test gets hold of the errors the compiler's own run reports.

  `async: false` because suppressing the compiler's own report means swapping
  the global `:standard_error` device, and four tests here swap the
  `:actor_resource` config.
  """
  use ExUnit.Case, async: false

  alias Ash.Resource.Change
  alias Ash.Resource.Info
  alias AshQuick.Test.VerifierErrors

  defmodule Domain do
    @moduledoc false
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered? true
    end
  end

  # A resource built from `body`. The template declares no bookkeeping, so a
  # probe claims all four fields and the transformer adds them. A test about one
  # field opts out of the other three in its `body`.
  defp probe(body) do
    name = "BookkeepingProbe#{:erlang.unique_integer([:positive])}"

    source = """
    defmodule #{name} do
      use Ash.Resource,
        domain: AshQuick.BookkeepingVerifierTest.Domain,
        extensions: [AshQuick]

      ash_quick do
        # A probe carries neither naming convention, so it says what it is
        # called rather than resolving to nothing.
        display do
          label :id
        end

        liveness do
          enabled? false
        end
      end

      #{body}
    end
    """

    VerifierErrors.compile(source)
    Module.concat([name])
  end

  defp stamp(%{change: {Change.RelateActor, opts}}),
    do: {:relate_actor, opts[:relationship], opts[:allow_nil?]}

  defp stamp(%{change: {AshQuick.Bookkeeping.StampWriter, opts}}),
    do: {:stamp_writer, opts[:relationship], opts[:ignore]}

  defp stamp(_change), do: nil

  # The errors the compiler would have raised for that probe.
  defp verifier_errors(body), do: VerifierErrors.errors(probe(body))

  # A writable actor column is refused by the transformer, which raises while
  # the probe compiles.
  defp refusal(body) do
    error = assert_raise Spark.Error.DslError, fn -> probe(body) end
    Exception.message(error)
  end

  defp message(body) do
    assert [%Spark.Error.DslError{} = error] = verifier_errors(body)
    Exception.message(error)
  end

  # Compiles `body` with another `:actor_resource` than the suite's. `nil` is
  # the only way to get a missing actor relationship: with one configured the
  # transformer adds it.
  #
  # The key is put, not deleted. It is read with `compile_env`, so a missing key
  # would fall back to the suite's compiled value.
  defp with_actor_resource(resource, fun) do
    original = Application.get_env(:ash_quick, :actor_resource)

    Application.put_env(:ash_quick, :actor_resource, resource)

    try do
      fun.()
    after
      Application.put_env(:ash_quick, :actor_resource, original)
    end
  end

  describe "what the transformer generates" do
    test "a resource declaring nothing gets all four, and they compile" do
      body = """
      attributes do
        uuid_primary_key :id
      end
      """

      assert verifier_errors(body) == []
      module = probe(body)

      inserted_at = Info.attribute(module, :inserted_at)
      updated_at = Info.attribute(module, :updated_at)

      # `always_select?` is why they are generated: a details header reads them
      # from a record whose select came from a QuickView's `fields:`.
      assert {inserted_at.public?, inserted_at.always_select?} == {true, true}
      assert {updated_at.public?, updated_at.always_select?} == {true, true}

      for field <- [:inserted_by, :updated_by] do
        relationship = Info.relationship(module, field)

        assert relationship.destination == AshQuick.Config.actor_resource()
        assert {relationship.allow_nil?, relationship.public?} == {false, true}

        # The probe is in this test's own domain, so this is the destination's
        # domain. The transformer reads it from the actor resource.
        assert relationship.domain == AshQuick.Test.Accounts

        # The `belongs_to` adds its own column, which
        # `AshQuick.Info.actor_attributes/1` reads back. Neither is writable:
        # only the stamp says who wrote a record.
        refute relationship.writable?
        refute Info.attribute(module, relationship.source_attribute).writable?
      end

      assert AshQuick.Info.actor_attributes(module) == [:inserted_by_id, :updated_by_id]
    end

    test "the actor is stamped, on create for inserted_by and on every write for updated_by" do
      module =
        probe("""
        attributes do
          uuid_primary_key :id
        end
        """)

      stamped =
        for type <- [:create, :update],
            change <- Info.changes(module, type),
            stamp = stamp(change),
            do: {type, stamp}

      # `allow_nil?: false` comes from `relate_actor/1`: the generated change is
      # built through the builtin, so it matches a hand-written `change
      # relate_actor(:inserted_by)`. An update stamps through `StampWriter`,
      # which only stamps a meaningful write and does not count the lock's
      # counter as one.
      assert Enum.sort(stamped) == [
               {:create, {:relate_actor, :inserted_by, false}},
               {:create, {:relate_actor, :updated_by, false}},
               {:update, {:stamp_writer, :updated_by, [:version]}}
             ]
    end

    test "an unversioned resource has no counter to leave out of the stamp" do
      module =
        probe("""
        ash_quick do
          versioning do
            enabled? false
          end
        end

        attributes do
          uuid_primary_key :id
        end
        """)

      assert {:stamp_writer, :updated_by, []} in Enum.map(Info.changes(module, :update), &stamp/1)
    end

    test "a field declared absent is not generated" do
      module =
        probe("""
        ash_quick do
          bookkeeping do
            updated_at false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
        end
        """)

      assert Info.attribute(module, :inserted_at)
      assert Info.relationship(module, :inserted_by)
      refute Info.attribute(module, :updated_at)
      refute Info.relationship(module, :updated_by)
      refute Info.attribute(module, :updated_by_id)
    end
  end

  describe "what the transformer leaves alone" do
    test "a hand-written relationship keeps its own options" do
      module =
        probe("""
        ash_quick do
          bookkeeping do
            updated_at false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
        end

        relationships do
          belongs_to :inserted_by, AshQuick.Test.Actor do
            domain AshQuick.Test.Accounts
            public? false
            allow_nil? true
            writable? false
          end
        end
        """)

      relationship = Info.relationship(module, :inserted_by)

      # A host that keeps a `public? false` or `allow_nil? true` actor
      # relationship means it. Generating over it would change what the API
      # exposes and what the column allows.
      assert {relationship.allow_nil?, relationship.public?} == {true, false}
    end

    test "a resource stamping inside one action is not also stamped globally" do
      module =
        probe("""
        ash_quick do
          bookkeeping do
            inserted_at false
            updated_at false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
        end

        relationships do
          belongs_to :inserted_by, AshQuick.Test.Actor do
            domain AshQuick.Test.Accounts
            writable? false
          end
        end

        actions do
          defaults [:read]

          create :file do
            change relate_actor(:inserted_by)
          end
        end
        """)

      # A resource that stamps `:inserted_by` inside one action means that
      # action only. A global change beside it would stamp twice, and on every
      # create. Auditing is on by default, so a probe carries the audit change.
      # Anything else here is a stamp.
      assert Enum.reject(
               Info.changes(module, :create),
               &match?(%{change: {AshQuick.Audit.Change, _opts}}, &1)
             ) == []
    end

    test "a resource stamping updated_by itself keeps its own stamp on every update" do
      module =
        probe("""
        attributes do
          uuid_primary_key :id
        end

        changes do
          change relate_actor(:updated_by)
        end
        """)

      # The hand-written stamp is the resource's own decision, so nothing
      # narrows it to meaningful writes.
      assert [{:relate_actor, :updated_by, false}] =
               module |> Info.changes(:update) |> Enum.map(&stamp/1) |> Enum.reject(&is_nil/1)
    end
  end

  describe "an actor relationship pointing at something other than the actor" do
    # `:inserted_by` as a relationship to something other than the configured
    # `:actor_resource`. Only the name suggests the actor, and the name must not
    # decide.
    defp foreign_actor(declaration) do
      """
      ash_quick do
        bookkeeping do
          inserted_at false
          updated_at false
          updated_by false
          #{declaration}
        end
      end

      attributes do
        uuid_primary_key :id
      end

      relationships do
        belongs_to :inserted_by, AshQuick.Test.Tenant do
          domain AshQuick.Test.Accounts
        end
      end
      """
    end

    test "does not compile while it is declared" do
      message = message(foreign_actor("inserted_by :inserted_by"))

      assert message =~
               "inserted_by names :inserted_by, which is a relationship to " <>
                 "AshQuick.Test.Tenant rather than to AshQuick.Test.Actor"

      # The fix is to disclaim it. The relationship is real and keeps its name.
      assert message =~ "inserted_by false"
    end

    test "is not stamped with the actor" do
      module = probe(foreign_actor("inserted_by :inserted_by"))

      # The verifier refuses this resource. The transformer is checked anyway,
      # because both must agree on what an actor relationship is: a
      # `relate_actor` here would write a user's id into a foreign key to
      # `sellers`.
      refute Enum.any?(
               Info.changes(module, :create),
               &match?(%{change: {Change.RelateActor, _}}, &1)
             )
    end

    test "declared absent, it compiles and its column stays under the lock" do
      body = foreign_actor("inserted_by false")

      assert verifier_errors(body) == []
      module = probe(body)

      # Kept as written and no longer counted as bookkeeping. So a write that
      # changes which seller a record points at bumps the optimistic lock, which
      # is right: it changes the record.
      assert Info.relationship(module, :inserted_by).destination == AshQuick.Test.Tenant
      assert AshQuick.Info.actor_fields(module) == []
      refute :inserted_by_id in AshQuick.Config.versioning_ignored_attributes(module)
      refute :inserted_by in AshQuick.Config.versioning_ignored_relationships(module)
    end
  end

  describe "what will not compile" do
    test "a field declared absent that the resource actually has" do
      message =
        message("""
        ash_quick do
          bookkeeping do
            inserted_at false
            inserted_by false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
          create_timestamp :inserted_at, always_select?: true
        end
        """)

      assert message =~
               "inserted_at defaults to :inserted_at, which this resource defines but declares absent"

      # The suggestion for this direction is to declare it, not to opt out.
      assert message =~ "inserted_at :inserted_at"
      refute message =~ "inserted_at false"
    end

    test "a hand-written timestamp that is not always_select?" do
      message =
        message("""
        ash_quick do
          bookkeeping do
            updated_at false
            inserted_by false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
          create_timestamp :inserted_at
        end
        """)

      assert message =~ "inserted_at names :inserted_at, which is not `always_select?: true`"
      assert message =~ "add that option to the attribute itself"
    end

    test "a hand-written actor relationship whose column is writable" do
      message =
        refusal("""
        ash_quick do
          bookkeeping do
            inserted_at false
            updated_at false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
        end

        relationships do
          belongs_to :inserted_by, AshQuick.Test.Actor do
            domain AshQuick.Test.Accounts
          end
        end
        """)

      assert message =~
               "inserted_by names :inserted_by, whose column :inserted_by_id is writable"

      assert message =~ "Add `writable?: false`"
    end

    test "a non-writable actor relationship that keeps its column writable" do
      message =
        refusal("""
        ash_quick do
          bookkeeping do
            inserted_at false
            updated_at false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
        end

        relationships do
          belongs_to :inserted_by, AshQuick.Test.Actor do
            domain AshQuick.Test.Accounts
            writable? false
            attribute_writable? true
          end
        end
        """)

      assert message =~
               "inserted_by names :inserted_by, whose column :inserted_by_id is writable"

      assert message =~ "drop any `attribute_writable? true`"
    end

    test "a hand-written actor column that is writable, under a define_attribute? false relationship" do
      message =
        refusal("""
        ash_quick do
          bookkeeping do
            inserted_at false
            updated_at false
            inserted_by false
          end
        end

        attributes do
          uuid_primary_key :id
          attribute :updated_by_id, :uuid, public?: true
        end

        relationships do
          belongs_to :updated_by, AshQuick.Test.Actor do
            domain AshQuick.Test.Accounts
            define_attribute? false
            writable? false
          end
        end
        """)

      # The relationship is not writable, but the column is, and `accept :*`
      # takes the column.
      assert message =~ "updated_by names :updated_by, whose column :updated_by_id is writable"
    end

    test "an actor declared with no :actor_resource configured to point it at" do
      with_actor_resource(nil, fn ->
        message =
          message("""
          ash_quick do
            bookkeeping do
              inserted_at false
              updated_at false
              updated_by false
            end
          end

          attributes do
            uuid_primary_key :id
          end
          """)

        assert message =~
                 "inserted_by is declared as :inserted_by, which this resource does not define"

        assert message =~ "inserted_by false"
      end)
    end

    test "an actor column is not an actor relationship" do
      with_actor_resource(nil, fn ->
        # `:inserted_by` names the relationship, and the ignore list reads the
        # source attribute from it. The column alone is not the declaration.
        message =
          message("""
          ash_quick do
            bookkeeping do
              inserted_at false
              updated_at false
              updated_by false
            end
          end

          attributes do
            uuid_primary_key :id
            attribute :inserted_by_id, :uuid
          end
          """)

        assert message =~
                 "inserted_by is declared as :inserted_by, which this resource does not define"
      end)
    end

    # The stamped relationship compiles. The header that renders it does not
    # work: `AshQuick.Info.display_label/1` raises for a resource without the
    # extension, and `AshQuick.LiveView.DetailsUtils.actor_load/1` calls it on
    # every details page. So the resource that stamps an actor is refused.
    test "the configured actor resource does not carry the extension" do
      with_actor_resource(AshQuick.Test.PlainRecord, fn ->
        message =
          message("""
          ash_quick do
            bookkeeping do
              inserted_at false
              updated_at false
            end
          end

          attributes do
            uuid_primary_key :id
          end
          """)

        assert message =~
                 "stamps an actor, and the configured `:actor_resource` " <>
                   "AshQuick.Test.PlainRecord does not carry the AshQuick extension"

        assert message =~ "extensions: [AshQuick, ...]"
      end)
    end

    test "a resource stamping no actor compiles against an unlabellable one" do
      with_actor_resource(AshQuick.Test.PlainRecord, fn ->
        assert verifier_errors("""
               ash_quick do
                 bookkeeping do
                   inserted_at false
                   updated_at false
                   inserted_by false
                   updated_by false
                 end
               end

               attributes do
                 uuid_primary_key :id
               end
               """) == []
      end)
    end
  end

  describe "Ash's own timestamps()" do
    test "satisfies the default names, and gets no second pair" do
      module =
        probe("""
        ash_quick do
          bookkeeping do
            inserted_by false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
          timestamps(always_select?: true)
        end
        """)

      timestamps =
        for %{type: Ash.Type.UtcDatetimeUsec, name: name} <- Info.attributes(module), do: name

      assert timestamps == [:inserted_at, :updated_at]
    end
  end

  describe "a renamed field" do
    test "is taken at its word, and generated under the name given" do
      module =
        probe("""
        ash_quick do
          bookkeeping do
            inserted_at :created_at
            updated_at false
            inserted_by false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
        end
        """)

      assert Info.attribute(module, :created_at).always_select?
      refute Info.attribute(module, :inserted_at)
    end

    test "does not satisfy itself with the conventionally-named one" do
      message =
        message("""
        ash_quick do
          bookkeeping do
            inserted_at :created_at
            updated_at false
            inserted_by false
            updated_by false
          end
        end

        attributes do
          uuid_primary_key :id
          create_timestamp :created_at
          create_timestamp :inserted_at, always_select?: true
        end
        """)

      # It does not matter that `:inserted_at` is present. The declaration named
      # `:created_at`, and that is the field every reader will use.
      assert message =~ "inserted_at names :created_at, which is not `always_select?: true`"
    end
  end
end
