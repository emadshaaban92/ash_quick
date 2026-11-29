defmodule AshQuick.Identity.Verifier do
  @moduledoc false
  # Refuses to compile a resource with the AshQuick extension that has no unique
  # `:id`.
  #
  # The views address a row by `:id`: DOM ids, row action events and the details
  # route (`/brands/:id`) all use it. Without a unique `:id`, row actions and
  # details pages pick the wrong row or none. A join resource with a composite
  # key is the usual case.
  #
  # `:id` does not have to be the primary key. An identity over `:id` alone is
  # enough.
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier

  @impl true
  def verify(dsl_state) do
    cond do
      is_nil(Ash.Resource.Info.attribute(dsl_state, :id)) -> {:error, missing_error(dsl_state)}
      unique_id?(dsl_state) -> :ok
      true -> {:error, ambiguous_error(dsl_state)}
    end
  end

  # `:id` as one column of a composite key is not unique.
  defp unique_id?(dsl_state) do
    Ash.Resource.Info.primary_key(dsl_state) == [:id] or
      Enum.any?(Ash.Resource.Info.identities(dsl_state), &(&1.keys == [:id]))
  end

  defp missing_error(dsl_state) do
    error(dsl_state, """
    #{module(dsl_state)} carries the AshQuick extension and has no `:id` attribute.

    AshQuick addresses a row by `:id`: a list row's DOM ids are built from it, \
    the row-action events push it back over the socket to say which record was \
    clicked, and a details route is `/<path>/:id`. Without one, every row in a \
    list shares the same element ids and no row action can name its record.

    This is about identity and not about labelling — what a record is called \
    is declared separately, under `ash_quick do display do label ... end end`.

    Either give the resource a surrogate key:

        attributes do
          uuid_primary_key :id
        end

    or drop the extension from a resource no QuickView will ever render. A \
    composite-keyed join resource is usually the second: adding a surrogate \
    key to one means dropping the composite primary key and re-adding the pair \
    as a unique identity, which is worth doing when a page needs it and not \
    before.
    """)
  end

  defp ambiguous_error(dsl_state) do
    error(dsl_state, """
    #{module(dsl_state)} carries the AshQuick extension and nothing makes its `:id` unique.

    AshQuick addresses a row by `:id` and expects one row back. The details \
    query filters `id == ^id` and reads it through `Ash.read_one/2`, which \
    answers with an error rather than a record when two rows match — the page \
    renders as not-found. A row action resolves its record by the first `:id` \
    on the page that matches, which is not necessarily the row clicked.

    Make `:id` the primary key:

        attributes do
          uuid_primary_key :id
        end

    or, when the resource is keyed on something else, declare the uniqueness \
    its `:id` already has:

        identities do
          identity :unique_id, [:id]
        end

    `:id` as one column of a composite primary key is neither — it repeats \
    across every row sharing it.
    """)
  end

  defp error(dsl_state, message) do
    Spark.Error.DslError.exception(
      module: Verifier.get_persisted(dsl_state, :module),
      path: [:ash_quick],
      message: message
    )
  end

  defp module(dsl_state), do: inspect(Verifier.get_persisted(dsl_state, :module))
end
