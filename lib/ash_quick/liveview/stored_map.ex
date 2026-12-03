defmodule AshQuick.LiveView.StoredMap do
  @moduledoc """
  Helpers to show a field that holds a map whose shape is only known at
  runtime. Such a field is an `Ash.Type.Map` (a `:map` attribute, `jsonb`
  on Postgres), an `Ash.Type.NewType` over one, or a list of either. The
  `changes` of an audit row is an example: the keys of each row are the
  attributes its write changed.

  The list page, the details page and the exports all read such a value
  here, so it looks the same everywhere:

    * `summary/1` is what a list cell shows: the first keys of a map with
      their values in short form, or the count of a list.
    * `tree/2` is what a details page shows: every key and value, with
      nested maps and lists as branches. It stops after a number of
      entries, so a huge value does not hang the page.
    * `json/2` is the value as JSON: indented for the Raw JSON of a details
      page, and compact for an export cell. A value nested deeper than the
      tree draws (`deeper?/2`) is compact on the details page too. Indented
      JSON repeats its indentation on every line, so its size grows with
      the square of the depth.

  Keys are read in sorted order, so a value looks the same however it was
  stored. AshQuick draws no form for such a value. Writing it is up to the
  host.

  An embedded resource's value is shown the same way, from its public
  attributes, with each `sensitive?` one masked.

  A value of an embed's attribute reads on a page as it does in a field of
  its own: an integer or a float grouped in the reader's locale, and a
  money, a date, a time or a timestamp in the reader's locale, a timestamp
  in the reader's zone. A number with no declared type, as in a map column
  or an embed's `:map` attribute, is shown as stored: it may be an id or a
  year. The JSON keeps the stored value.

  These functions are not in `AshQuick.Components`, because every QuickView
  imports that module, and a public function there could clash with a host
  function of the same name.
  """

  alias Ash.Type.NewType

  # The marker Ash itself uses for a hidden value (`Ash.Helpers.redact/1`). An
  # audit row stores it in place of a sensitive value.
  @redacted "**redacted**"

  # How much of a map a list cell shows: the number of keys, and the length of
  # each value and key.
  @inline_keys 4
  @inline_value_length 24
  @key_length 24

  # The default depth of `tree/2`.
  @tree_depth 32

  @typedoc """
  A branch or leaf of `tree/2`. `key` is the map key it was stored under, or
  the item's position, counted from 1, in a list. A `:map` or `:list` node
  holds its `size`, the `children` shown and how many were `omitted`.
  """
  @type tree_node ::
          %{key: String.t() | pos_integer, kind: :scalar, value: term}
          | %{
              key: String.t() | pos_integer,
              kind: :map | :list,
              size: non_neg_integer,
              children: [tree_node],
              omitted: non_neg_integer
            }

  @doc """
  Whether `field` holds a map of unknown shape, or a list of them: its type
  is `Ash.Type.Map`, or an `Ash.Type.NewType` over it.
  """
  @spec field?(%{type: Ash.Type.t()} | nil) :: boolean
  def field?(%{type: {:array, type}}), do: map_type?(type)
  def field?(%{type: type}), do: map_type?(type)
  def field?(_field), do: false

  defp map_type?(Ash.Type.Map), do: true

  defp map_type?(type) when is_atom(type) do
    NewType.new_type?(type) and map_type?(NewType.subtype_of(type))
  end

  defp map_type?(_type), do: false

  @doc """
  What a list cell shows for `value`:

    * `:empty` for an empty map or list;
    * `{:pairs, [{key, short}], more}` for a map: its first #{@inline_keys}
      keys, each with its value in `t:short/0` form, and how many keys it
      has past those;
    * `{:items, count}` for a list.
  """
  @spec summary(map | list) ::
          :empty
          | {:pairs, [{String.t(), short}], non_neg_integer}
          | {:items, pos_integer}
  def summary(value) when value == %{} or value == [], do: :empty
  def summary(value) when is_list(value), do: {:items, length(value)}

  def summary(value) when is_map(value) do
    {shown, rest} = value |> entries() |> Enum.split(@inline_keys)

    {:pairs, Enum.map(shown, fn {key, v} -> {cut(key, @key_length), short(v)} end), length(rest)}
  end

  @typedoc """
  A value as a list cell shows it:

    * `{:scalar, value}`, a string cut short;
    * `{:inline, [{key, value}]}` for a small map, read as
      `{key: value, ...}`: each value a scalar cut short, or a nested map or
      list by its size;
    * `{:map, size}` or `{:list, length}` for a bigger map, or any list.
  """
  @type short ::
          {:scalar, term}
          | {:inline,
             [{String.t(), {:scalar, term} | {:map, non_neg_integer} | {:list, non_neg_integer}}]}
          | {:map, non_neg_integer}
          | {:list, non_neg_integer}

  defp short(value)
       when value != %{} and is_non_struct_map(value) and map_size(value) <= @inline_keys do
    {:inline, Enum.map(entries(value), fn {key, v} -> {cut(key, @key_length), size(v)} end)}
  end

  defp short(value), do: size(value)

  defp size(value) when is_list(value), do: {:list, length(value)}
  defp size(value) when is_non_struct_map(value), do: {:map, map_size(value)}
  defp size(value), do: {:scalar, cut_value(value)}

  @doc """
  The entries of `value` as `t:tree_node/0`s, and how many top-level
  entries were left out.

  Nodes are counted depth first, one for each key or item. No node is built
  after `:limit` (default 500). A branch reached after that has no
  children, and says how many it left out.

  No node is built deeper than `:depth` branches (default #{@tree_depth}).
  Without that, a chain of nested maps would use the whole limit on one
  path, and a browser cannot draw a page nested that deep.
  """
  @spec tree(map | list, keyword) :: {[tree_node], non_neg_integer}
  def tree(value, opts \\ []) do
    limit = Keyword.get(opts, :limit, 500)
    depth = Keyword.get(opts, :depth, @tree_depth)
    {nodes, omitted, _budget} = children(value, limit, depth)
    {nodes, omitted}
  end

  defp children(value, budget, 0), do: {[], count(value), budget}

  defp children(value, budget, depth) do
    {nodes, budget, omitted} =
      value
      |> entries()
      |> Enum.reduce({[], budget, 0}, fn
        _entry, {nodes, 0, omitted} ->
          {nodes, 0, omitted + 1}

        {key, v}, {nodes, budget, omitted} ->
          {node, budget} = tree_node(key, v, budget - 1, depth - 1)
          {[node | nodes], budget, omitted}
      end)

    {Enum.reverse(nodes), omitted, budget}
  end

  defp tree_node(key, value, budget, depth) when is_list(value) or is_non_struct_map(value) do
    {children, omitted, budget} = children(value, budget, depth)
    kind = if is_list(value), do: :list, else: :map

    {%{key: key, kind: kind, size: count(value), children: children, omitted: omitted}, budget}
  end

  defp tree_node(key, value, budget, _depth),
    do: {%{key: key, kind: :scalar, value: value}, budget}

  defp count(value) when is_list(value), do: length(value)
  defp count(value), do: map_size(value)

  @doc """
  Whether `value` nests maps or lists more than `depth` levels deep. The
  value itself is the first level. The default is #{@tree_depth}, the same
  as in `tree/2`, so this says whether `tree/2` would cut the value short.
  It stops at the first branch it finds past that depth.
  """
  @spec deeper?(term, non_neg_integer) :: boolean
  def deeper?(value, depth \\ @tree_depth)

  def deeper?(value, 0) when is_list(value) or is_non_struct_map(value),
    do: value != [] and value != %{}

  def deeper?(value, depth) when is_list(value),
    do: Enum.any?(value, &deeper?(&1, depth - 1))

  def deeper?(value, depth) when is_non_struct_map(value),
    do: Enum.any?(value, fn {_key, v} -> deeper?(v, depth - 1) end)

  def deeper?(_value, _depth), do: false

  @doc """
  `value` as JSON: compact by default, indented with `pretty: true`. A value
  that JSON cannot hold (a tuple, a pid, a key that is not text) is written
  as Elixir inspects it.
  """
  @spec json(term, keyword) :: String.t()
  def json(value, opts \\ []) do
    pretty? = Keyword.get(opts, :pretty, false)

    case encode(value, pretty?) do
      {:ok, json} -> json
      :error -> inspect(value, pretty: pretty?, limit: :infinity, printable_limit: :infinity)
    end
  end

  # Jason raises for a map key with no `String.Chars`, such as a tuple.
  defp encode(value, pretty?) do
    case Jason.encode(value, pretty: pretty?) do
      {:ok, json} -> {:ok, json}
      {:error, _error} -> :error
    end
  rescue
    Protocol.UndefinedError -> :error
  end

  @doc """
  The marker that Ash stores in place of a value it does not print. A page
  draws it as a mask.
  """
  @spec redacted() :: String.t()
  def redacted, do: @redacted

  @doc """
  Whether `value` is the marker `redacted/0` gives.
  """
  @spec redacted?(term) :: boolean
  def redacted?(value), do: value == @redacted

  @doc """
  `text` cut to `length` characters, with an ellipsis when it was longer.

      iex> AshQuick.LiveView.StoredMap.cut("abcdef", 3)
      "ab…"
  """
  @spec cut(String.t(), pos_integer) :: String.t()
  def cut(text, length) do
    if String.length(text) > length, do: String.slice(text, 0, length - 1) <> "…", else: text
  end

  # A map's entries in key order, with keys as text. A list's items are keyed by
  # position, from 1.
  defp entries(value) when is_list(value) do
    value |> Enum.with_index(1) |> Enum.map(fn {item, i} -> {i, item} end)
  end

  defp entries(value) when is_map(value) do
    value
    |> Enum.map(fn {key, v} -> {key_text(key), v} end)
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp key_text(key) when is_binary(key), do: key
  defp key_text(key) when is_atom(key), do: Atom.to_string(key)
  defp key_text(key), do: inspect(key)

  defp cut_value(value) when is_binary(value) do
    if redacted?(value), do: value, else: cut(value, @inline_value_length)
  end

  defp cut_value(value), do: value
end
