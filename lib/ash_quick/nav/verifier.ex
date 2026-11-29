defmodule AshQuick.Nav.Verifier do
  @moduledoc false
  # Refuses to compile a nav whose declarations contradict each other.
  #
  # Only the declaration is checked. Reading the router here would be a compile
  # cycle, so route and role checks are left to `mix ash_quick.check`.
  use Spark.Dsl.Verifier

  alias AshQuick.Nav.Entry
  alias AshQuick.Nav.Group
  alias Spark.Dsl.Verifier

  @impl true
  def verify(dsl_state) do
    entities = Verifier.get_entities(dsl_state, [:nav])
    entries = Enum.filter(entities, &is_struct(&1, Entry))
    groups = Enum.filter(entities, &is_struct(&1, Group))

    with :ok <- verify_unique_entries(entries, dsl_state),
         :ok <- verify_unique_groups(groups, dsl_state),
         :ok <- verify_paths(entries, groups, dsl_state) do
      verify_non_empty_groups(groups, dsl_state)
    end
  end

  # A path identifies an entry, so it can be declared once.
  defp verify_unique_entries(entries, dsl_state) do
    case duplicates(Enum.map(entries, & &1.path)) do
      [] ->
        :ok

      paths ->
        error(dsl_state, """
        these paths are declared as an entry more than once: #{inspect(paths)}

        A path is one entry. To put it under two headings, name it from both \
        groups — a group holds path references, so the same path may appear in \
        any number of them.
        """)
    end
  end

  defp verify_unique_groups(groups, dsl_state) do
    case duplicates(Enum.map(groups, & &1.label)) do
      [] ->
        :ok

      labels ->
        error(dsl_state, """
        these group labels are declared more than once: #{inspect(labels)}

        A label is a heading in the sidebar and a tile in the grid, so two \
        groups sharing one render as two of each. Merge their paths into a \
        single group.
        """)
    end
  end

  # Paths are compared as strings, so one without a leading slash matches
  # nothing.
  defp verify_paths(entries, groups, dsl_state) do
    declared = Enum.map(entries, & &1.path) ++ Enum.flat_map(groups, & &1.paths)

    case Enum.reject(declared, &String.starts_with?(&1, "/")) do
      [] ->
        :ok

      paths ->
        error(dsl_state, """
        these paths do not start with a slash: #{inspect(paths)}

        A nav path is written exactly as the router serves it.
        """)
    end
  end

  defp verify_non_empty_groups(groups, dsl_state) do
    case Enum.filter(groups, &(&1.paths == [])) do
      [] ->
        :ok

      groups ->
        error(dsl_state, """
        these groups name no paths: #{inspect(Enum.map(groups, & &1.label))}

        A group with nothing in it renders nowhere — the sidebar drops a \
        heading with no entries under it and the grid has no path to link a \
        tile to.
        """)
    end
  end

  defp duplicates(values) do
    values
    |> Enum.frequencies()
    |> Enum.filter(fn {_value, count} -> count > 1 end)
    |> Enum.map(&elem(&1, 0))
  end

  defp error(dsl_state, message) do
    {:error,
     Spark.Error.DslError.exception(
       module: Verifier.get_persisted(dsl_state, :module),
       path: [:nav],
       message: message
     )}
  end
end
