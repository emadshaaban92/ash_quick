defmodule ExampleWeb.FormModel do
  @moduledoc """
  A model of a nested form, kept beside a page while `ExampleWeb.FormWalk`
  steps it. It holds each row the person sees, where the row came from (a
  stored row, or none for a row added on the page), and what was typed into
  it. It knows nothing of how the page builds its form: a page's own rules
  turn it into what a save must store.

  A node is a map: `:origin`, the stored row as a plain map or `nil`;
  `:typed`, the text typed into each field; `:lists`, the rows of each list
  sub-form; `:touched`, the lists a row was added to or removed from;
  `:singles`, the node of each single sub-form, or `nil`. A node
  over a stored union member also holds the member's name under `:union`,
  and a member that is no map is held as `%{value: member}`.
  """

  @doc """
  A node over `origin`, a stored row as a plain map, or `nil` for a new row.
  `shape` names the sub-forms: `%{lists: %{"items" => shape}, singles: %{}}`.
  """
  def node({type, member}, shape) do
    origin = if is_map(member), do: member, else: %{value: member}
    origin |> node(shape) |> Map.put(:union, type)
  end

  def node(origin, shape) do
    lists =
      Map.new(Map.get(shape, :lists, %{}), fn {name, inner} ->
        rows = (origin && Map.get(origin, String.to_existing_atom(name))) || []
        {name, Enum.map(rows, &node(&1, inner))}
      end)

    singles =
      Map.new(Map.get(shape, :singles, %{}), fn {name, inner} ->
        case origin && Map.get(origin, String.to_existing_atom(name)) do
          nil -> {name, nil}
          stored -> {name, node(stored, inner)}
        end
      end)

    %{origin: origin, typed: %{}, lists: lists, singles: singles, shape: shape, touched: []}
  end

  @doc "The node as it was opened: its typing and its rows' typing dropped."
  def reset(nil), do: nil
  def reset(node), do: node.origin |> node(node.shape) |> Map.merge(Map.take(node, [:union]))

  @doc "The node with what was typed into `fields` dropped."
  def drop_typed(node, fields), do: %{node | typed: Map.drop(node.typed, fields)}

  @doc "The model after a step that `ExampleWeb.FormWalk.step/3` ran."
  def apply(root, {:add, path}) do
    update(root, path_keys(path), fn {:list, rows, shape} -> rows ++ [node(nil, shape)] end)
  end

  def apply(root, {:remove, path}) do
    {keys, [last]} = Enum.split(path_keys(path), -1)

    case Integer.parse(last) do
      {index, ""} -> update(root, keys, fn {:list, rows, _} -> List.delete_at(rows, index) end)
      _ -> update(root, path_keys(path), fn {:single, _, _} -> nil end)
    end
  end

  def apply(root, {kind, {name, text}}) when kind in [:type, :select] do
    {keys, [field]} = Enum.split(path_keys(name), -1)

    update(root, keys, fn
      {:single, node, _shape} -> put_in(node.typed[field], text)
      node -> put_in(node.typed[field], text)
    end)
  end

  def apply(root, {:sort, {path, order}}) do
    update(root, path_keys(path), fn {:list, rows, _} ->
      Enum.map(order, &Enum.at(rows, String.to_integer(&1)))
    end)
  end

  defp path_keys(name), do: name |> ExampleWeb.FormWalk.keys() |> tl()

  # Walks `keys` from the root and answers the node there, or the list or the
  # single sub-form there as `{:list, rows, shape}` or `{:single, node, shape}`.
  defp update(node, [], fun) when is_map(node), do: fun.(node)

  defp update(node, [key | rest], fun) do
    cond do
      Map.has_key?(node.lists, key) ->
        shape = node.shape.lists[key]
        rows = node.lists[key]

        rows =
          case rest do
            [] ->
              fun.({:list, rows, shape})

            [index | deeper] ->
              List.update_at(rows, String.to_integer(index), &update(&1, deeper, fun))
          end

        node = if rest == [], do: %{node | touched: Enum.uniq([key | node.touched])}, else: node
        put_in(node.lists[key], rows)

      Map.has_key?(node.singles, key) ->
        shape = node.shape.singles[key]
        inner = node.singles[key] || node(nil, shape)

        inner =
          case rest do
            [] -> fun.({:single, inner, shape})
            deeper -> update(inner, deeper, fun)
          end

        put_in(node.singles[key], inner)
    end
  end

  @doc """
  The value a field holds: what was typed, cast as `resource` casts it, else
  the stored row's value, else the field's default. A text the field cannot
  cast throws `:refused`.
  """
  def value(node, resource, field) do
    case Map.fetch(node.typed, to_string(field)) do
      {:ok, text} -> cast(resource, field, text)
      :error -> held(node, resource, field)
    end
  end

  @doc "The value a field the page holds back keeps: the stored row's, else the default."
  def held(%{origin: nil}, resource, field), do: default(resource, field)
  def held(%{origin: origin}, _resource, field), do: Map.get(origin, field)

  defp default(resource, field) do
    case Ash.Resource.Info.attribute(resource, field).default do
      fun when is_function(fun) -> fun.()
      value -> value
    end
  end

  defp cast(resource, field, text) do
    attribute = Ash.Resource.Info.attribute(resource, field)

    with {:ok, value} <- Ash.Type.cast_input(attribute.type, text, attribute.constraints),
         {:ok, value} <- Ash.Type.apply_constraints(attribute.type, value, attribute.constraints) do
      value
    else
      _ -> throw(:refused)
    end
  end

  @doc "Throws `:refused` unless `ok?`."
  def require!(ok?), do: ok? || throw(:refused)

  @doc """
  Answers `{:ok, value}` for what `fun` builds, or `:refused` when it throws
  `:refused`.
  """
  def expect(fun) do
    {:ok, fun.()}
  catch
    :refused -> :refused
  end

  @doc """
  The part of `stored` that `expected` names: the same keys of each map, and
  every row of a list read through the first expected row's keys.
  """
  def project(expected, stored) when is_map(expected) and not is_struct(expected) do
    if is_map(stored),
      do: Map.new(expected, fn {k, v} -> {k, project(v, Map.get(stored, k))} end),
      else: stored
  end

  def project([first | _], stored) when is_list(stored),
    do: Enum.map(stored, &project(first, &1))

  def project(_expected, stored), do: stored

  @dropped [
    :id,
    :__meta__,
    :__metadata__,
    :__lateral_join_source__,
    :aggregates,
    :calculations,
    :__order__,
    :seat
  ]

  @doc """
  A stored record or row as plain maps, without the keys that differ between
  two records saved alike: ids, keys ending in `_id`, and Ash's bookkeeping.
  """
  def plain(%Ash.NotLoaded{}), do: :not_loaded
  def plain(%Ash.Union{type: type, value: value}), do: {type, plain(value)}

  def plain(%_{} = struct) do
    if Ash.Resource.Info.resource?(struct.__struct__) do
      struct
      |> Map.from_struct()
      |> Map.drop(@dropped)
      |> Map.reject(fn {k, _} -> String.ends_with?(to_string(k), "_id") end)
      |> Map.new(fn {k, v} -> {k, plain(v)} end)
    else
      struct
    end
  end

  def plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  def plain(value), do: value
end
