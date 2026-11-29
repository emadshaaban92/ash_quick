defmodule AshQuick.IdentityVerifierTest do
  @moduledoc """
  What the identity verifier will not let compile.

  AshQuick addresses a row by `:id` — DOM ids, the row-action events pushed back
  over the socket, the details route — none of which is about what the record is
  called. Addressing *a* row is the whole of it, so the attribute has to be both
  present and unique, and each half fails on its own with its own message.

  What arms it is the requirement that every resource AshQuick names carries
  the extension, which puts a composite-keyed join resource one ordinary PR
  away from a page whose rows all share the same element ids.

  Each probe is compiled through `AshQuick.Test.VerifierErrors`, which says how
  a test gets hold of the errors the compiler's own run reports.

  `async: false` because suppressing the compiler's own report means swapping the
  global `:standard_error` device.
  """
  use ExUnit.Case, async: false

  alias AshQuick.Test.VerifierErrors

  defmodule Domain do
    @moduledoc false
    use Ash.Domain, validate_config_inclusion?: false

    resources do
      allow_unregistered? true
    end
  end

  # A resource built from `body`. Bookkeeping is declared absent, so a probe
  # about identity only reports on identity.
  defp probe(body) do
    name = "IdentityProbe#{:erlang.unique_integer([:positive])}"

    source = """
    defmodule #{name} do
      use Ash.Resource,
        domain: AshQuick.IdentityVerifierTest.Domain,
        extensions: [AshQuick]

      ash_quick do
        bookkeeping do
          inserted_at false
          updated_at false
          inserted_by false
          updated_by false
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

  # The errors the compiler would have raised for that probe.
  defp verifier_errors(body), do: VerifierErrors.errors(probe(body))

  defp message(body) do
    assert [%Spark.Error.DslError{} = error] = verifier_errors(body)
    Exception.message(error)
  end

  test "a composite primary key and no :id does not compile" do
    # A join resource keyed by the two columns it joins. It has a real label, so
    # only identity fails.
    message =
      message("""
      attributes do
        attribute :name, :string, public?: true
      end

      relationships do
        belongs_to :left, AshQuick.Test.Tenant do
          domain AshQuick.Test.Accounts
          primary_key? true
          allow_nil? false
        end

        belongs_to :right, AshQuick.Test.Actor do
          domain AshQuick.Test.Accounts
          primary_key? true
          allow_nil? false
        end
      end
      """)

    assert message =~ "carries the AshQuick extension and has no `:id` attribute"

    # The message must be about row addressing, not labelling. Otherwise a
    # reader would add a `label` declaration and get the same error.
    assert message =~ "AshQuick addresses a row by `:id`"
    assert message =~ "about identity and not about labelling"

    # Both ways out, since which one is right depends on whether the resource is
    # ever meant to be rendered.
    assert message =~ "uuid_primary_key :id"
    assert message =~ "drop the extension from a resource no QuickView will ever render"
  end

  test "a primary key by another name is still no :id" do
    # The row-action events push `%{id: record.id}`, so the field is required,
    # not the key. A resource keyed on `:code` has no such value.
    assert message("""
           attributes do
             attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
             attribute :name, :string, public?: true
           end
           """) =~ "has no `:id` attribute"
  end

  test "an :id that is not the primary key satisfies it, once it is unique" do
    # Not tightened to the primary key on purpose. The views read the attribute
    # and never `Ash.Resource.Info.primary_key/1`, so a resource keyed on
    # something else passes by declaring that its `:id` is unique.
    assert verifier_errors("""
           attributes do
             attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
             attribute :id, :uuid, allow_nil?: false, public?: true
             attribute :name, :string, public?: true
           end

           identities do
             identity :unique_id, [:id]
           end
           """) == []
  end

  test "an :id nothing makes unique does not compile" do
    # The same probe without the identity. Presence alone is not enough:
    # `load_record!/3` filters `id == ^id` through `Ash.read_one/2`, and a row
    # action takes the first matching `:id` on the page. A repeated id gives a
    # not-found details page and an action on the wrong row.
    message =
      message("""
      attributes do
        attribute :code, :string, primary_key?: true, allow_nil?: false, public?: true
        attribute :id, :uuid, allow_nil?: false, public?: true
        attribute :name, :string, public?: true
      end
      """)

    assert message =~ "nothing makes its `:id` unique"

    # Both fixes are named. The resource already has its own key, so adding the
    # identity is the likely one.
    assert message =~ "identity :unique_id, [:id]"
    assert message =~ "uuid_primary_key :id"

    # The failure must have its own message. Told only that the resource "has no
    # :id", the reader would look for an attribute that is there.
    refute message =~ "has no `:id` attribute"
  end

  test "an :id that is one column of a composite key does not compile" do
    # It is present and it is part of the primary key, and it still repeats
    # across every row sharing it.
    assert message("""
           attributes do
             attribute :id, :uuid, primary_key?: true, allow_nil?: false, public?: true
             attribute :revision, :integer, primary_key?: true, allow_nil?: false, public?: true
             attribute :name, :string, public?: true
           end
           """) =~ "nothing makes its `:id` unique"
  end

  test "a resource with :id compiles" do
    assert verifier_errors("""
           attributes do
             uuid_primary_key :id
             attribute :name, :string, public?: true
           end
           """) == []
  end
end
