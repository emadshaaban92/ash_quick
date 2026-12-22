defmodule AshQuick.Test.Generators do
  @moduledoc """
  The values the property tests are run over.

  `StreamData` comes with Ash, which requires it. A `mix.exs` entry of our own
  would reach every host: Mix refuses `only: :test` on a dependency that Ash
  requires in all environments.
  """
  use ExUnitProperties

  alias AshQuick.LiveView.CustomFilter

  # Longer than an atom can be, which `String.to_existing_atom/1` meets when a
  # link names a field or an argument.
  @long_name String.duplicate("a", 300)

  @url_keys ~w(id action limit page search sort selected_filters custom_filter
               show_custom_filter arg__search arg__no_such_argument_anywhere
               arg__ foo) ++ ["arg__" <> @long_name]

  @doc "Text as a visitor could type it, with the characters a URL escapes."
  def text(opts \\ []) do
    opts = Keyword.put_new(opts, :max_length, 10)

    one_of([
      string(:printable, opts),
      string([?a..?c, ?0..?9, ?\s, ?+, ?/, ?=, ?&, ?%, ?-, ?_, ?,, ?.], opts)
    ])
  end

  @doc """
  A map of at most `max` entries.

  `StreamData.map_of/3` raises when it draws the same key ten times over, which
  small text does once in many thousand runs. Here an equal key replaces the
  one before it.
  """
  def small_map(key, value, max),
    do: {key, value} |> list_of(max_length: max) |> map(&Map.new/1)

  @doc "The params of a page's query string, any key holding text, a list or a map."
  def url_params do
    query_of(one_of([url_value(), nested_url_value()]))
  end

  @doc "`url_params/0` with text alone, as `URI.decode_query/1` gives them."
  def flat_url_params, do: query_of(url_value())

  defp query_of(value), do: @url_keys |> Map.new(&{&1, value}) |> optional_map()

  defp url_value do
    frequency([
      {3, text()},
      {2, map(integer(-5..1_000), &to_string/1)},
      {1, member_of(["create", "update", "-name", "a,b", "99999999999999999999"])},
      {1, map(filter(), &CustomFilter.to_string!/1)}
    ])
  end

  defp nested_url_value do
    one_of([list_of(text(), max_length: 2), small_map(text(), text(), 2)])
  end

  @doc """
  A filter as the form writes it: groups holding rows and groups, each row with
  a value its operator takes. Most are within the bounds of a link, and some
  are nested too deep.
  """
  def filter do
    rows = list_of(row_or_group(), min_length: 1, max_length: 4)

    {member_of(~w(and or)), rows}
    |> map(fn {operator, rows} -> group(operator, rows) end)
    |> small()
  end

  defp row_or_group do
    tree(row(), fn child ->
      gen all operator <- member_of(~w(and or)),
              children <- list_of(child, min_length: 1, max_length: 3) do
        group(operator, children)
      end
    end)
  end

  defp group(operator, children),
    do: %CustomFilter{uuid: Ash.UUID.generate(), operator: operator, children: children}

  defp row, do: one_of([field_row(), map_row()])

  defp field_row do
    gen all name <- member_of(~w(code count brand.name)),
            operator <- member_of(CustomFilter.operators() -- ~w(has_key missing_key)),
            value <- row_value(CustomFilter.value_shape(operator)) do
      %CustomFilter{
        uuid: Ash.UUID.generate(),
        field_name: name,
        operator: operator,
        value: value
      }
    end
  end

  defp map_row do
    gen all path <- key_path(),
            operator <- member_of(~w(contains equals gt has_key)),
            value <- row_value(CustomFilter.value_shape(operator)) do
      %CustomFilter{
        uuid: Ash.UUID.generate(),
        field_name: "changes",
        operator: operator,
        value: value,
        path: path
      }
    end
  end

  defp row_value(:none), do: constant("")
  defp row_value(:list), do: list_of(text(), max_length: 3)
  defp row_value(_shape), do: text()

  @doc "A key path as a map row holds one: keys with no dot, each trimmed."
  def key_path do
    text()
    |> map(&(&1 |> String.replace([".", <<0>>], "") |> String.trim()))
    |> list_of(max_length: 3)
    |> map(fn keys -> Enum.reject(keys, &(&1 == "")) end)
  end

  @doc "Any JSON value."
  def json do
    tree(json_scalar(), fn child ->
      one_of([list_of(child, max_length: 3), small_map(text(), child, 3)])
    end)
    |> small()
  end

  defp json_scalar, do: one_of([constant(nil), boolean(), integer(), float(), text()])

  @doc """
  JSON shaped like a filter, with names, operators and values a form would not
  write in any of its places: what somebody edits a link into.
  """
  def forged_filter do
    forged_node(constant([]))
    |> tree(fn child -> forged_node(list_of(child, max_length: 3)) end)
    |> small()
  end

  defp forged_node(children) do
    node =
      optional_map(
        %{
          "operator" => forged(CustomFilter.operators() ++ ~w(and or eq not brand)),
          "field_name" => forged(~w(code count brand brand.name not and secret)),
          "value" => frequency([{4, text()}, {1, json()}]),
          "children" => frequency([{8, children}, {1, json()}]),
          "path" => frequency([{8, constant(nil)}, {1, json()}]),
          "uuid" => json(),
          "__struct__" => text()
        },
        ["children", "path", "uuid", "__struct__"]
      )

    # Any key that is no field refuses the whole filter, so few nodes hold one.
    frequency([{30, node}, {1, map(node, &Map.put(&1, @long_name, 1))}])
  end

  # A generator's size grows with each run, and a tree's with it: past this one,
  # a run takes longer without reaching a shape the smaller ones do not.
  defp small(generator), do: scale(generator, &min(&1, 25))

  defp forged(names), do: frequency([{12, member_of(names)}, {1, json()}])
end
