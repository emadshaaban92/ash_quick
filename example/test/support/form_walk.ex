defmodule ExampleWeb.FormWalk do
  @moduledoc """
  Steps a LiveView form the way a person does: Add, ✕, typing, picking, and
  a reorder as a template's `_sort_` input posts it. The steps offered come
  from the page, so a walk only does what the page draws.

  A walk is drawn as a list of `{choice, value}` integer pairs. Each pair
  picks one of the steps the page offers at that moment, and a value for it.
  StreamData shrinks a failing walk to fewer and smaller pairs.
  """
  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  @form "form[phx-submit=save]"

  @doc "The selector of the form a walk steps."
  def form, do: @form

  @doc "A walk of up to `max` steps."
  def steps(max) do
    StreamData.list_of(
      StreamData.tuple({StreamData.integer(0..10_000), StreamData.integer(0..10_000)}),
      max_length: max
    )
  end

  @doc """
  Runs one drawn pair on `view` and answers the step it ran, or `nil` when
  the page offers none.

  Options: `:picks`, a map from a field's name to the values its picker
  offers; `:sort`, true to also reorder lists of two or more rows; `:skip`,
  input names never typed into.
  """
  def step(view, drawn, opts \\ []) do
    case pick(view, drawn, opts) do
      nil -> nil
      step -> tap(step, &run(view, &1))
    end
  end

  @doc "The step `step/3` would run, not yet run."
  def pick(view, {choice, value}, opts \\ []) do
    case offered(view, opts) do
      [] -> nil
      offered -> offered |> Enum.at(rem(choice, length(offered))) |> resolve(value)
    end
  end

  defp offered(view, opts) do
    doc = view |> render() |> LazyHTML.from_fragment()
    skip = Keyword.get(opts, :skip, [])

    adds =
      doc
      |> LazyHTML.query("#{@form} [phx-click=add-form]")
      |> Enum.map(&{:add, attribute(&1, "phx-value-path")})

    removes =
      doc
      |> LazyHTML.query("#{@form} [phx-click=remove-form]")
      |> Enum.map(&{:remove, attribute(&1, "phx-value-path")})

    texts =
      doc
      |> LazyHTML.query(
        "#{@form} input[name]:not([type=hidden]):not([type=file]):not([type=checkbox]):not([type=radio]):not([readonly]):not([disabled])"
      )
      |> Enum.map(&attribute(&1, "name"))
      |> Enum.reject(&(&1 in skip))
      |> Enum.map(&{:type, &1})

    selects =
      doc
      |> LazyHTML.query("#{@form} select[name]:not([disabled])")
      |> Enum.map(fn node ->
        options =
          node
          |> LazyHTML.query("option")
          |> Enum.map(&attribute(&1, "value"))
          |> Enum.reject(&(&1 in [nil, ""]))

        {:select, attribute(node, "name"), options}
      end)
      |> Enum.reject(fn {_, _, options} -> options == [] end)

    picks = picks(doc, Keyword.get(opts, :picks, %{}))
    sorts = if opts[:sort], do: sorts(removes), else: []

    Enum.uniq(adds) ++ removes ++ texts ++ selects ++ selects ++ picks ++ sorts ++ adds
  end

  defp picks(doc, picks) do
    doc
    |> LazyHTML.query("#{@form} input[data-picker-value][name]")
    |> Enum.map(&attribute(&1, "name"))
    |> Enum.flat_map(fn name ->
      case Map.fetch(picks, last_key(name)) do
        {:ok, options} -> [{:select, name, options}]
        :error -> []
      end
    end)
  end

  # Each list with two or more rows, read from the rows' ✕ buttons.
  defp sorts(removes) do
    removes
    |> Enum.map(fn {:remove, path} -> Regex.run(~r/^(.*)\[\d+\]$/, path) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies_by(fn [_, list] -> list end)
    |> Enum.filter(fn {_, count} -> count >= 2 end)
    |> Enum.sort()
    |> Enum.map(fn {list, count} -> {:sort, list, count} end)
  end

  @values ["7", "SN-", "x", ""]

  defp resolve({:type, name}, value) do
    text = Enum.at(@values, rem(value, length(@values)))
    text = if text == "SN-", do: "SN-#{rem(div(value, 4), 99) + 1}", else: text
    {:type, {name, text}}
  end

  defp resolve({:select, name, options}, value),
    do: {:select, {name, Enum.at(options, rem(value, length(options)))}}

  defp resolve({:sort, list, count}, value) do
    i = rem(value, count)
    j = rem(div(value, count), count)
    j = if i == j, do: rem(i + 1, count), else: j
    order = 0..(count - 1) |> Enum.to_list() |> swap(i, j)
    {:sort, {list, Enum.map(order, &to_string/1)}}
  end

  defp resolve(step, _value), do: step

  defp swap(list, i, j) do
    list |> List.replace_at(i, Enum.at(list, j)) |> List.replace_at(j, Enum.at(list, i))
  end

  @doc "Runs a step that `step/3` answered, on any view."
  def run(view, {:add, path}) do
    view |> element("#{@form} [phx-click=add-form][phx-value-path='#{path}']") |> render_click()
  end

  def run(view, {:remove, path}) do
    view
    |> element("#{@form} [phx-click=remove-form][phx-value-path='#{path}']")
    |> render_click()
  end

  def run(view, {:type, {name, value}}), do: change_field(view, name, value)
  def run(view, {:select, {name, value}}), do: change_field(view, name, value)

  def run(view, {:sort, {list, order}}) do
    [_form | keys] = keys(list)
    {parents, [field]} = Enum.split(keys, -1)
    params = view |> page_pairs() |> decode()

    params =
      update_in(params, ["form" | parents], &Map.put(&1 || %{}, "_sort_#{field}", order))

    validate(view, Map.put(params, "_target", ["form" | keys]))
  end

  defp change_field(view, name, value) do
    params =
      view
      |> page_pairs()
      |> Enum.reject(fn {n, _} -> n == name end)
      |> Kernel.++([{name, value}])
      |> decode()

    validate(view, Map.put(params, "_target", keys(name)))
  end

  defp validate(view, params) do
    capture_log(fn -> render_change(view, "validate", params) end)
  end

  @doc ~s|The keys of an input name: `"form[items][0]"` is `["form", "items", "0"]`.|
  def keys(name), do: name |> String.replace("]", "") |> String.split("[")

  defp last_key(name), do: name |> keys() |> List.last()

  @doc "What the form posts, under its `form` key."
  def page_params(view), do: view |> page_pairs() |> decode() |> Map.get("form", %{})

  defp page_pairs(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(
      "#{@form} input[name]:not([type=file]):not([type=checkbox]):not([type=radio]), " <>
        "#{@form} input[type=checkbox][checked], #{@form} input[type=radio][checked], " <>
        "#{@form} select[name], #{@form} textarea[name]"
    )
    |> Enum.map(&{attribute(&1, "name"), value(&1)})
  end

  defp decode(pairs), do: pairs |> URI.encode_query() |> Plug.Conn.Query.decode()

  @doc "Params without the page's own bookkeeping, which may differ between two views."
  def strip(params) when is_map(params) do
    params
    |> Map.reject(fn {k, _} ->
      k in ["_persistent_id", "_touched"] or String.starts_with?(k, "_used_")
    end)
    |> Map.new(fn {k, v} -> {k, strip(v)} end)
  end

  def strip(value), do: value

  defp value(node) do
    if LazyHTML.tag(node) == ["textarea"] do
      LazyHTML.text(node)
    else
      case node |> LazyHTML.query("option[selected]") |> Enum.to_list() do
        [option | _] -> attribute(option, "value") || ""
        [] -> attribute(node, "value") || ""
      end
    end
  end

  defp attribute(node, name), do: node |> LazyHTML.attribute(name) |> List.first()
end
