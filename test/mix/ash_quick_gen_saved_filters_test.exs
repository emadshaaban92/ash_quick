defmodule Mix.Tasks.AshQuick.Gen.SavedFiltersTest do
  @moduledoc """
  The store of saved filters, as `mix ash_quick.gen.saved_filters` and the
  installer generate it.

  What they write is asserted as source. Who may read and change a saved
  filter is a question about the compiled resource, so the generated store is
  compiled too, once owned by an actor with a UUID key and once by one with
  an integer key, and its policies are run.
  """
  # Not async: while it runs a task, Igniter loads the project's generated
  # `config.exs` into the live application env, `:saved_filter_resource`
  # included.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  import Igniter.Test

  alias AshQuick.SavedFilter.Store

  @store "lib/test/saved_filters/saved_filter.ex"
  @domain "lib/test/saved_filters.ex"

  @uuid_user """
  defmodule Test.Accounts.User do
    use Ash.Resource, domain: Test.Accounts, data_layer: Ash.DataLayer.Ets

    attributes do
      uuid_primary_key :id
      attribute :name, :string, public?: true
    end
  end
  """

  @integer_user """
  defmodule Test.Accounts.User do
    use Ash.Resource, domain: Test.Accounts, data_layer: Ash.DataLayer.Ets

    attributes do
      integer_primary_key :id
      attribute :name, :string, public?: true
    end
  end
  """

  @accounts """
  defmodule Test.Accounts do
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      resource Test.Accounts.User
    end
  end
  """

  @repo """
  defmodule Test.Repo do
    use AshPostgres.Repo, otp_app: :test
  end
  """

  @mix_exs """
  defmodule Test.MixProject do
    use Mix.Project

    def project do
      [app: :test, version: "0.1.0", elixir: "~> 1.19", deps: deps()]
    end

    defp deps do
      [{:ash_postgres, "~> 2.0"}]
    end
  end
  """

  defp generate(
         user \\ @uuid_user,
         argv \\ ["--actor-resource", "Test.Accounts.User"],
         extra \\ %{}
       ) do
    test_project(files: Map.merge(%{"lib/test/accounts/user.ex" => user}, extra))
    |> Igniter.compose_task("ash_quick.gen.saved_filters", argv)
  end

  defp with_repo, do: %{"mix.exs" => @mix_exs, "lib/test/repo.ex" => @repo}

  describe "mix ash_quick.gen.saved_filters" do
    test "generates the store in a domain of its own, names it in config, and queues " <>
           "the migration" do
      igniter = generate()

      assert created(igniter, @store) =~ "defmodule Test.SavedFilters.SavedFilter do"
      assert created(igniter, @domain) =~ ~r/resource[ (]Test\.SavedFilters\.SavedFilter/

      assert created(igniter, "config/config.exs") =~
               "config :ash_quick, saved_filter_resource: Test.SavedFilters.SavedFilter"

      assert_has_task(igniter, "ash.codegen", ["add_saved_filters"])
      assert_has_notice(igniter, &(&1 =~ "sees and changes only their own"))
    end

    test "takes the store's name, and its domain from the name" do
      igniter =
        generate(@uuid_user, ["Test.Lists.Kept", "--actor-resource", "Test.Accounts.User"])

      assert created(igniter, "lib/test/lists/kept.ex") =~ "domain: Test.Lists"
      assert created(igniter, "lib/test/lists.ex") =~ ~r/resource[ (]Test\.Lists\.Kept/

      assert created(igniter, "config/config.exs") =~ "saved_filter_resource: Test.Lists.Kept"
    end

    test "owns each filter by the actor resource, which the configuration names unsaid" do
      assert created(generate(), @store) =~ ~r/belongs_to[ (]:owner, Test\.Accounts\.User/

      # This suite's own `:actor_resource`.
      configured = generate(@uuid_user, [])
      actor = AshQuick.Config.actor_resource()
      assert created(configured, @store) =~ "belongs_to :owner, #{inspect(actor)}"
    end

    test "holds what AshQuick writes, and nothing a caller could own another's filter by" do
      source = created(generate(), @store)

      assert source =~ ~r/accept[ (]\[:name, :filter, :resource, :context\]/
      assert source =~ ~r/accept[ (]\[:name\]/
      assert source =~ ~r/change[ (]relate_actor\(:owner\)/
      refute source =~ ~r/accept.*owner/
      assert source =~ ~r/identity[ (]:unique_name, \[:owner_id, :resource, :name\]/
      assert source =~ "max_length: #{Store.name_max_length()}"
      refute source =~ "extensions: [AshQuick]"
    end

    test "is a Postgres table whose rows go with their owner, when the project has a repo" do
      source =
        created(
          generate(@uuid_user, ["--actor-resource", "Test.Accounts.User"], with_repo()),
          @store
        )

      assert source =~ "data_layer: AshPostgres.DataLayer"
      assert source =~ ~r/table[ (]"saved_filters"/
      assert source =~ ~r/repo[ (]Test\.Repo/
      assert source =~ ~r/reference[ (]:owner, on_delete: :delete/
    end

    test "uses the repo `--repo` names when the project has several, without asking" do
      second = String.replace(@repo, "Test.Repo", "Test.OtherRepo")
      files = Map.put(with_repo(), "lib/test/other_repo.ex", second)
      argv = ["--actor-resource", "Test.Accounts.User", "--repo", "Test.OtherRepo"]

      assert created(generate(@uuid_user, argv, files), @store) =~ ~r/repo[ (]Test\.OtherRepo/
    end

    test "warns that nothing is kept when the project has no repo" do
      igniter = generate()

      refute created(igniter, @store) =~ "data_layer"
      assert_has_warning(igniter, &(&1 =~ "no saved filter is kept anywhere"))
    end

    test "writes the owner's key type only for an integer key" do
      refute created(generate(@uuid_user), @store) =~ "attribute_type"
      assert created(generate(@integer_user), @store) =~ ~r/attribute_type[ (]:integer/
    end

    test "leaves a store that already exists as it is, and still names it" do
      existing = "defmodule Test.SavedFilters.SavedFilter do\n  # Mine.\nend\n"

      igniter =
        generate(@uuid_user, ["--actor-resource", "Test.Accounts.User"], %{@store => existing})

      assert created(igniter, @store) == existing

      assert created(igniter, "config/config.exs") =~
               "saved_filter_resource: Test.SavedFilters.SavedFilter"
    end

    test "refuses without an actor resource, since a saved filter needs an owner" do
      original = Application.get_env(:ash_quick, :actor_resource)
      Application.put_env(:ash_quick, :actor_resource, nil)

      try do
        igniter = generate(@uuid_user, [])
        assert Enum.any?(igniter.issues, &(&1 =~ "needs an owner"))
      after
        Application.put_env(:ash_quick, :actor_resource, original)
      end
    end
  end

  describe "the generated store, compiled" do
    for {label, user, first, second} <- [
          {"a UUID", @uuid_user, "0191d7a0-0000-7000-8000-000000000001",
           "0191d7a0-0000-7000-8000-000000000002"},
          {"an integer", @integer_user, 1, 2}
        ] do
      test "owned by an actor with #{label} key: a person reads, renames and deletes only " <>
             "what they saved" do
        {store, user} = compile(generate(unquote(user)))
        owner = struct!(user, id: unquote(first))
        other = struct!(user, id: unquote(second))

        assert Store.violations(store) == []

        assert {:ok, saved} = save(store, owner, "Mine")
        assert saved.owner_id == owner.id
        assert {:ok, _theirs} = save(store, other, "Theirs")

        assert {:error, _nobody} = save(store, nil, "Nobody's")

        assert [%{name: "Mine"}] = Ash.read!(store, actor: owner)
        assert [%{name: "Theirs"}] = Ash.read!(store, actor: other)
        assert {:error, %Ash.Error.Forbidden{}} = Ash.read(store, actor: nil)

        # What the list asks before it draws Rename and Delete.
        assert Ash.can?({saved, :update}, owner)
        assert Ash.can?({saved, :destroy}, owner)
        refute Ash.can?({saved, :update}, other)
        refute Ash.can?({saved, :destroy}, other)

        assert {:error, %Ash.Error.Forbidden{}} =
                 Ash.update(saved, %{name: "Taken over"}, actor: other)

        assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(saved, actor: other)

        assert {:ok, %{name: "Renamed"}} = Ash.update(saved, %{name: "Renamed"}, actor: owner)

        # A caller cannot name another owner.
        assert {:error, %Ash.Error.Invalid{}} =
                 store
                 |> Ash.Changeset.for_create(
                   :create,
                   %{name: "Planted", filter: "x", resource: "R", owner_id: other.id},
                   actor: owner
                 )
                 |> Ash.create()

        assert :ok = Ash.destroy(saved, actor: owner)
        assert [] = Ash.read!(store, actor: owner)
      end
    end

    test "a name is held to its length" do
      {store, user} = compile(generate())
      owner = struct!(user, id: "0191d7a0-0000-7000-8000-000000000001")

      assert {:error, %Ash.Error.Invalid{}} =
               save(store, owner, String.duplicate("n", Store.name_max_length() + 1))

      assert {:ok, _saved} = save(store, owner, String.duplicate("n", Store.name_max_length()))
    end
  end

  defp save(store, actor, name) do
    store
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, filter: "text", resource: "Test.Thing", context: %{"quick_view" => "P"}},
      actor: actor
    )
    |> Ash.create()
  end

  # The generated store and its domain with the user resource and its domain,
  # compiled under a namespace of their own. The store was generated with no
  # repo, so it is given ETS to keep its rows in. ETS cannot hold an identity,
  # and the read Ash would check it with makes an update not atomic, so the
  # identity is left out here and asserted as source.
  defp compile(igniter) do
    namespace = "SavedFiltersProbe#{:erlang.unique_integer([:positive])}"

    source =
      [
        @accounts,
        created(igniter, "lib/test/accounts/user.ex"),
        created(igniter, @domain),
        created(igniter, @store)
      ]
      |> Enum.join("\n")
      |> String.replace(
        "authorizers: [Ash.Policy.Authorizer]",
        "data_layer: Ash.DataLayer.Ets,\n    authorizers: [Ash.Policy.Authorizer]"
      )
      |> String.replace(
        ~r/identity[ (]:unique_name, \[:owner_id, :resource, :name\]\)?/,
        ""
      )
      |> String.replace(~r/\bTest\./, namespace <> ".")

    # A verifier reports on stderr and does not raise from
    # `Code.compile_string/1`. The domains are not in this app's `ash_domains`,
    # which Ash also warns about there.
    output = capture_io(:stderr, fn -> Code.compile_string(source) end)
    refute output =~ "Error", output

    {Module.concat([namespace, "SavedFilters", "SavedFilter"]),
     Module.concat([namespace, "Accounts", "User"])}
  end

  defp created(igniter, path) do
    igniter.rewrite |> Rewrite.source!(path) |> Rewrite.Source.get(:content)
  end
end
