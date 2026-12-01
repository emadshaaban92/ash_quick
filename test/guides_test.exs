defmodule AshQuick.GuidesTest do
  @moduledoc """
  Keeps the README, the guides and the agent skill in step with the code:
  their `iex>` examples run as doctests, their Elixir examples parse, and
  each module, function or callback they name in full, in backticks of its
  own, exists and is public.
  """
  use ExUnit.Case, async: true

  @skill "usage-rules/skills/ash-quick/SKILL.md"

  @files ["README.md", "usage-rules.md", @skill | Path.wildcard("guides/*.md")]

  for file <- @files, File.read!(file) =~ "iex>" do
    doctest_file(file)
  end

  for file <- @files do
    @external_resource file
    @file_name file
    @text File.read!(file)

    test "#{file}: every Elixir example parses" do
      for block <- elixir_blocks(@text), not (block =~ "iex>") do
        assert parses?(block),
               "#{@file_name} has an Elixir example that does not parse:\n\n#{block}"
      end
    end

    test "#{file}: every module and function it names exists" do
      for reference <- references(@text) do
        assert exists?(reference), "#{@file_name} names `#{reference}`, which does not exist"
      end
    end

    # The skill is not an ExDoc extra, so `mix docs --warnings-as-errors`
    # does not catch a hidden name in it.
    test "#{file}: every module and function it names is public" do
      for reference <- references(@text), exists?(reference) do
        refute hidden?(reference), "#{@file_name} names `#{reference}`, which is hidden"
      end
    end
  end

  # Agents pick a skill by the frontmatter alone, and skill loaders refuse a
  # description over 1024 characters.
  test "the skill has a name and a description" do
    [_, frontmatter | _] = @skill |> File.read!() |> String.split("---\n", parts: 3)

    assert frontmatter =~ ~r/^name: ash-quick$/m
    assert [_, description] = Regex.run(~r/^description: "(.+)"$/m, frontmatter)
    assert String.length(description) <= 1024
  end

  defp elixir_blocks(text) do
    ~r/```elixir\n(.*?)```/s
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(fn [block] -> dedent(block) end)
  end

  # A block inside a list item is indented with it.
  defp dedent(block) do
    lines = String.split(block, "\n")

    indent =
      lines
      |> Enum.reject(&(String.trim(&1) == ""))
      |> Enum.map(&(String.length(&1) - String.length(String.trim_leading(&1))))
      |> Enum.min(fn -> 0 end)

    Enum.map_join(lines, "\n", &String.slice(&1, indent..-1//1))
  end

  # Some examples are a piece of a keyword list, such as one config entry, so
  # they only parse inside brackets.
  defp parses?(block) do
    match?({:ok, _}, Code.string_to_quoted(block)) or
      match?({:ok, _}, Code.string_to_quoted("[" <> block <> "]"))
  end

  # `AshQuick.Config`, `AshQuick.can?/4`, `c:AshQuick.Storage.url/2` and the
  # same for `Mix.Tasks.AshQuick`, as written in backticks.
  defp references(text) do
    ~r/`((?:c:)?(?:Mix\.Tasks\.)?AshQuick(?:\.[A-Z][A-Za-z0-9]*)*(?:\.[a-z_]+[?!]?\/\d+)?)`/
    |> Regex.scan(text, capture: :all_but_first)
    |> List.flatten()
    |> Enum.uniq()
  end

  defp exists?("c:" <> reference) do
    {module, name, arity} = split(reference)
    {name, arity} in module.behaviour_info(:callbacks)
  end

  defp exists?(reference) do
    case split(reference) do
      {module, name, arity} ->
        Code.ensure_loaded?(module) and
          (function_exported?(module, name, arity) or macro_exported?(module, name, arity))

      module ->
        Code.ensure_loaded?(module)
    end
  end

  defp hidden?("c:" <> reference) do
    {module, _name, _arity} = split(reference)
    hidden?(inspect(module))
  end

  defp hidden?(reference) do
    case split(reference) do
      {module, name, arity} ->
        hidden?(inspect(module)) or hidden_function?(module, name, arity)

      module ->
        match?({:docs_v1, _, _, _, :hidden, _, _}, Code.fetch_docs(module))
    end
  end

  # A function with default arguments has one entry, under its highest arity.
  defp hidden_function?(module, name, arity) do
    {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(module)

    Enum.any?(docs, fn
      {{kind, ^name, max}, _, _, :hidden, meta} when kind in [:function, :macro] ->
        arity in (max - Map.get(meta, :defaults, 0))..max//1

      _ ->
        false
    end)
  end

  defp split(reference) do
    case Regex.run(~r/^(.*)\.([a-z_]+[?!]?)\/(\d+)$/, reference) do
      [_, module, name, arity] ->
        {Module.concat([module]), String.to_atom(name), String.to_integer(arity)}

      nil ->
        Module.concat([reference])
    end
  end
end
