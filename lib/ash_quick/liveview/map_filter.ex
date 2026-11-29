defmodule AshQuick.LiveView.MapFilter do
  @moduledoc false
  # A filter row on a map column, whose keys are only known at runtime, such as
  # an audit row's `changes`. The row names a key path, `["price", "to"]`, or
  # none to search every value at any depth.
  #
  # It is run in Postgres as an SQL/JSON path, `changes @? '$."price"."to" ? (@
  # > 10)'`, so it is only offered on an AshPostgres resource. Ash's `get_path`
  # with a cast would raise when one row holds `"abc"` where the others hold
  # numbers. A path just does not match such a value.
  #
  # The path is built as text and passed as a bound parameter. Every key and
  # string in it is a quoted JSON string, so typed text cannot change the path.
  #
  # Postgres's lax mode reads through arrays: `$."items"."sku"` finds the `sku`
  # of each item.

  use Gettext, backend: AshQuick.Gettext

  require Ash.Expr
  import Ash.Expr, only: [expr: 1, ref: 1]

  # The operators that take a value, in the form's order.
  @operators ~w(contains not_contains equals not_equals starts_with ends_with gt gte lt lte)

  # The operators that ask whether a key exists. A key holding `null` exists.
  @key_operators ~w(has_key missing_key)

  @doc "The operators a map row compares a value by, in the form's order."
  def operators, do: @operators

  @doc "The operators a map row asks whether its key is there by."
  def key_operators, do: @key_operators

  @doc """
  Whether the filter offers `field` of `resource` as a map, with a key path:
  an attribute of `Ash.Type.Map`, or a type built on it, on an AshPostgres
  resource. A list of maps is stored as an array of `jsonb`, which a path
  does not read, and a calculation or aggregate typed as a map need not be
  `jsonb` at all, so neither is.
  """
  def offered?(resource, %Ash.Resource.Attribute{type: type}),
    do: map_type?(type) and Ash.DataLayer.data_layer(resource) == AshPostgres.DataLayer

  def offered?(_resource, _field), do: false

  @doc "Whether `type` is `Ash.Type.Map`, or a type built on it."
  def map_type?({:array, _type}), do: false

  def map_type?(type) do
    type = Ash.Type.get_type(type)

    cond do
      type == Ash.Type.Map ->
        true

      is_atom(type) and Ash.Type.NewType.new_type?(type) ->
        map_type?(Ash.Type.NewType.subtype_of(type))

      true ->
        false
    end
  end

  @doc """
  Whether `row`, a `CustomFilter` holding a key path, is one the form could
  have written: a path of keys, an operator a map row offers, and a value it
  can take. Asking whether a key is there needs a key.
  """
  def readable?(%{path: path, operator: operator, value: value}) when is_list(path) do
    Enum.all?(path, &key?/1) and
      cond do
        operator in @key_operators -> path != []
        operator in @operators -> scalar?(value)
        true -> false
      end
  end

  def readable?(_row), do: false

  # A key must be non-empty, trimmed and without a dot, because the form shows
  # the path joined with dots.
  defp key?(key),
    do:
      is_binary(key) and key != "" and key == String.trim(key) and
        not String.contains?(key, [".", <<0>>])

  defp scalar?(value),
    do: is_nil(value) or is_binary(value) or is_number(value) or is_boolean(value)

  @doc """
  The message the form shows under a map row it will not apply, or `nil`:
  one asking whether a key is there without naming the key.
  """
  def row_error(%{path: [], operator: operator}) when operator in @key_operators,
    do: gettext("type the key to look for")

  def row_error(_row), do: nil

  @doc """
  The key path a visitor types, `price.to`, as the keys a row holds: split at
  each dot, each trimmed, blanks dropped.
  """
  def parse_path(text) when is_binary(text) do
    text
    |> String.split(".")
    |> Enum.map(&(&1 |> String.replace(<<0>>, "") |> String.trim()))
    |> Enum.reject(&(&1 == ""))
  end

  def parse_path(_text), do: []

  @doc "A row's key path as the form's input shows it: its keys joined by dots."
  def path_text(path) when is_list(path), do: Enum.map_join(path, ".", &to_string/1)
  def path_text(_path), do: ""

  @doc """
  What a map row's field and key path read as on a chip: "Changes › price ›
  to", or with no key, "Changes › any key".
  """
  def path_label(field_label, []), do: gettext("%{field} › any key", field: field_label)

  def path_label(field_label, path) when is_list(path),
    do: Enum.join([field_label | Enum.map(path, &to_string/1)], " › ")

  @doc """
  The Ash expression a map row filters by, on the attribute `name` of the
  resource the row is asked of, or `nil` when it filters by nothing: no
  value to compare with, or no key to look for.
  """
  def build(name, path, operator, value)

  def build(_name, [], operator, _value) when operator in @key_operators, do: nil

  def build(name, path, "has_key", _value), do: seen(name, matches(name, target(path)))

  def build(name, path, "missing_key", _value),
    do: expr(is_nil(^ref(name)) or not (^negated(name, target(path))))

  def build(name, path, operator, value) when operator in @operators do
    case text(value) do
      "" ->
        nil

      value ->
        case operator do
          "not_equals" -> seen(name, without(name, path, predicate("equals", value)))
          "not_contains" -> seen(name, without(name, path, predicate("contains", value)))
          operator -> seen(name, matches(name, filtered(path, predicate(operator, value))))
        end
    end
  end

  def build(_name, _path, _operator, _value), do: nil

  # A row only matches where the reader may see the map. Ash never reaches the
  # column inside a fragment, so the fragment would answer from a value a field
  # policy hides, and Contains could read it back one character at a time. So
  # the plain reference is checked first. `ListFilterGuard` refuses Key Missing
  # on a map hidden on some rows.
  defp seen(name, matches), do: expr(not is_nil(^ref(name)) and ^matches)

  # Not Equals and Not Contains match a row whose map has the key with no
  # matching value there. With no key, a map with no matching value anywhere.
  defp without(name, path, predicate),
    do: expr(^matches(name, target(path)) and not (^negated(name, filtered(path, predicate))))

  # A bare `col @? path`, so a GIN index on the column can be used. The path is
  # bound as text and cast inside a scalar subselect: under a generic plan a
  # bare cast would run once per row. A `?` in a fragment is a slot, so the
  # operator's is escaped.
  #
  # Built as the function itself, not `expr(fragment(...))`. A filter's input
  # accepts no fragment by name, or a link could write any SQL. This fragment is
  # written here, and the link only gives its path's keys and value.
  defp matches(name, json_path),
    do: path_query("(? @\\? (select (?::text)::jsonpath))", name, json_path)

  # The same for use under a `not`. A `NULL` column gives `NULL`, so it is
  # turned into `false`.
  defp negated(name, json_path),
    do: path_query("coalesce(? @\\? (select (?::text)::jsonpath), false)", name, json_path)

  defp path_query(sql, name, json_path) do
    {:ok, fragment} = Ash.Query.Function.Fragment.new([sql, ref(name), json_path])
    fragment
  end

  # The value at the key path, or with no key every value at any depth.
  defp target([]), do: "$.**"
  defp target(path), do: "$" <> Enum.map_join(path, &("." <> string(&1)))

  defp filtered(path, predicate), do: "#{target(path)} ? (#{predicate})"

  # Equals is loose: `10` matches the number and the texts `"10"` and `"10.00"`,
  # and `true` matches the boolean and the text. An audit row holds a decimal as
  # text, `"229.00"`.
  defp predicate("equals", value) do
    ["@ == #{string(value)}"]
    |> Kernel.++(if number = number(value), do: ["@.number() == #{number}"], else: [])
    |> Kernel.++(if boolean = boolean(value), do: ["@ == #{boolean}"], else: [])
    |> Enum.join(" || ")
  end

  # Compared as numbers when the value is a number, else as text, so ISO 8601
  # dates compare in time order.
  defp predicate(operator, value) when operator in ~w(gt gte lt lte) do
    case number(value) do
      nil -> "@ #{comparison(operator)} #{string(value)}"
      number -> "@.number() #{comparison(operator)} #{number}"
    end
  end

  # Case-insensitive and literal: regex characters in the value are escaped.
  # `.string()` reads numbers and booleans as text, so Contains `10` finds
  # `100`.
  defp predicate("contains", value), do: like("#{escape(value)}")
  defp predicate("starts_with", value), do: like("^#{escape(value)}")
  defp predicate("ends_with", value), do: like("#{escape(value)}$")

  defp like(pattern), do: ~s[@.string() like_regex #{string(pattern)} flag "i"]

  defp comparison("gt"), do: ">"
  defp comparison("gte"), do: ">="
  defp comparison("lt"), do: "<"
  defp comparison("lte"), do: "<="

  # A plain decimal of at most 100 digits, such as `10`, `-3` or `1.50`. Leading
  # zeros are dropped, because JSON refuses `007`. `Decimal` is not used: it
  # raises on more than about 40 digits.
  defp number(value) do
    case Regex.run(~r/\A(-?)(\d{1,100})((?:\.\d{1,100})?)\z/, value) do
      [_value, sign, whole, fraction] ->
        whole = String.trim_leading(whole, "0")
        sign <> if(whole == "", do: "0", else: whole) <> fraction

      nil ->
        nil
    end
  end

  defp boolean(value) when value in ~w(true false), do: value
  defp boolean(_value), do: nil

  # A value as trimmed text.
  defp text(nil), do: ""
  defp text(value) when is_binary(value), do: value |> String.replace(<<0>>, "") |> String.trim()
  defp text(value), do: value |> to_string() |> text()

  # A quoted JSON string. A NUL is dropped, because `jsonb` cannot hold one.
  defp string(value), do: value |> String.replace(<<0>>, "") |> JSON.encode!()

  # Escapes every ASCII punctuation character a regex could read as syntax.
  # Postgres reads a backslash before anything but a letter or digit as that
  # character itself, so over-escaping is safe.
  defp escape(value),
    do: Regex.replace(~r/[\x21-\x2f\x3a-\x40\x5b-\x60\x7b-\x7e]/, value, "\\\\\\0")
end
