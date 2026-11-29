defmodule AshQuick.DoctestsTest do
  @moduledoc """
  Fails when a module's docs hold an `iex>` example that no test runs with
  `doctest`. An example that never runs can go wrong without anyone noticing.
  """
  use ExUnit.Case, async: true

  test "every module with an iex> example in its docs is doctested" do
    {:ok, modules} = :application.get_key(:ash_quick, :modules)
    doctested = doctested_names()

    missing =
      for module <- modules, iex_example?(module), not doctested?(module, doctested) do
        inspect(module)
      end

    assert missing == [],
           "these modules have `iex>` examples, but no test runs `doctest` on them: " <>
             Enum.join(missing, ", ")
  end

  # The names after `doctest` in the test files. A test may name the module
  # by an alias, so a name is matched against the end of the full name.
  defp doctested_names do
    for file <- Path.wildcard("test/**/*_test.exs"),
        [name] <-
          Regex.scan(~r/^\s*doctest\s+([A-Z][\w.]*)/m, File.read!(file), capture: :all_but_first),
        do: name
  end

  defp doctested?(module, names) do
    full = inspect(module)
    Enum.any?(names, &(&1 == full or String.ends_with?(full, "." <> &1)))
  end

  defp iex_example?(module) do
    case Code.fetch_docs(module) do
      {:docs_v1, _, _, _, moduledoc, _, docs} ->
        Enum.any?([moduledoc | Enum.map(docs, &elem(&1, 3))], &(text(&1) =~ "iex>"))

      _ ->
        false
    end
  end

  defp text(%{"en" => text}), do: text
  defp text(_), do: ""
end
