defmodule AshQuick.LiveView.Components.FilterChips do
  @moduledoc false
  use Phoenix.Component
  use Gettext, backend: AshQuick.Gettext
  import AshQuick.Components, only: [icon: 1]

  alias AshQuick.Labels
  alias AshQuick.LiveView.Components.FieldValue
  alias AshQuick.LiveView.Components.FilterForm
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.FilterField
  alias AshQuick.LiveView.FilterRecords
  alias AshQuick.LiveView.MapFilter
  alias AshQuick.LiveView.QuickField
  alias AshQuick.LiveView.URLParams
  alias Phoenix.LiveView.JS

  @doc """
  The applied filter as chips above the list, so a filtered list does not pass
  for the whole one. Each top-level row is a chip whose ✕ drops it; a group of
  rows is one chip that opens the modal, since a group's rows only mean
  something together. Nothing renders without a filter.

  Read from the params the page was built from, so a row dropped before the
  read (a hidden field, or a filter the read refused) has no chip. A record
  row's chip names the records it holds, as `records` gives them; without
  it, they are read here, in one query per row's field through the
  destination's lookup action with the reader's scope.
  """
  attr :resource, :atom, required: true
  attr :params, :map, required: true
  attr :path, :string, required: true
  attr :scope, :any, default: nil, doc: "the reader's scope, whose zone a timestamp reads in"

  attr :records, :map,
    default: nil,
    doc:
      "the options naming the records each record row holds, by field name and id, as " <>
        "`AshQuick.LiveView.FilterRecords.held_by_field/3` reads them where the list is read"

  attr :columns, :list,
    default: [],
    doc: "the list's `QuickField`s, whose labels name a chip's field as its column does"

  attr :named, :list,
    default: [],
    doc:
      "the ticked predefined and saved filters, each `%{name: ..., label: ...}` with the " <>
        "name `toggle-filter` takes, and for a saved one `saved: %Ticked{}`"

  attr :saveable, :boolean,
    default: false,
    doc: "whether the reader may save the custom filter applied, which draws the Save button"

  def filter_chips(assigns) do
    %{resource: resource, params: params, scope: scope} = assigns
    filter = params.custom_filter

    assigns =
      assign(assigns,
        filter: filter,
        chips: if(filter, do: CustomFilter.chips(filter), else: []),
        fields:
          if(filter, do: CustomFilter.fields_by_name(resource, params.filterable), else: %{}),
        labels: column_labels(assigns.columns),
        records:
          assigns.records || (filter && FilterRecords.held_by_field(resource, params, scope)) ||
            %{}
      )

    ~H"""
    <div
      :if={@chips != [] or @named != []}
      id="ash-quick-filter-chips"
      class="flex flex-wrap items-center gap-2 px-4 pb-4"
    >
      <.named_chip
        :for={{named, index} <- Enum.with_index(@named)}
        id={"ash-quick-named-chip-#{index}"}
        named={named}
        resource={@resource}
        labels={@labels}
        scope={@scope}
      />
      <span
        :if={@filter != nil and @filter.operator == "or" and length(@chips) > 1}
        class="text-sm opacity-70"
      >
        {gettext("Any of:")}
      </span>
      <.chip
        :for={node <- @chips}
        node={node}
        resource={@resource}
        fields={@fields}
        labels={@labels}
        records={@records}
        scope={@scope}
      />
      <button
        :if={@saveable and @chips != []}
        type="button"
        id="ash-quick-save-filter-button"
        class="btn btn-ghost btn-xs"
        phx-click="saved_filter_open_save"
      >
        <.icon name="hero-bookmark" class="w-3.5 h-3.5" /> {gettext("Save this filter")}
      </button>
      <.link
        :if={length(@chips) + length(@named) > 1}
        id="ash-quick-filter-clear"
        patch={URLParams.full_path(@path, URLParams.clear_filters(@params))}
        class="btn btn-ghost btn-xs"
      >
        {gettext("Clear all")}
      </.link>
    </div>
    """
  end

  # A ticked predefined or saved filter: its name, and a ✕ that unticks it. A
  # saved one's `title` says what it filters by. A predefined one has none: its
  # expression is the host's code, which has no such words.
  attr :id, :string, required: true
  attr :named, :map, required: true
  attr :resource, :atom, required: true
  attr :labels, :map, required: true
  attr :scope, :any, default: nil

  defp named_chip(assigns) do
    assigns =
      assign(assigns,
        title:
          case assigns.named[:saved] do
            nil -> nil
            saved -> filter_words(saved, assigns.resource, assigns.labels, assigns.scope)
          end
      )

    ~H"""
    <span
      class="badge badge-lg badge-soft badge-primary h-auto min-h-8 max-w-full gap-1 py-1 pe-1"
      data-filter-chip="named"
      data-named-filter={@named.name}
      title={@title}
    >
      <span id={"#{@id}-text"} class="min-w-0 break-words">
        <.icon :if={@named[:saved]} name="hero-bookmark" class="w-3.5 h-3.5 opacity-70" />
        {@named.label}
      </span>
      <span id={"#{@id}-remove"} hidden>{gettext("Remove filter")}</span>
      <button
        type="button"
        phx-click={JS.push("toggle-filter", value: %{"name" => @named.name})}
        class="btn btn-ghost btn-xs btn-circle shrink-0"
        aria-labelledby={"#{@id}-remove #{@id}-text"}
        data-remove-filter
      >
        <.icon name="hero-x-mark" class="w-3.5 h-3.5" />
      </button>
    </span>
    """
  end

  @doc """
  What a ticked saved filter filters by, as text: the words of the chips its
  rows would have, joined by "and", or by "or" under an Or root. The words
  are the ones `chip_words/1` draws, with the markup taken off.
  """
  def filter_words(%{filter: %CustomFilter{} = filter} = saved, resource, labels, scope) do
    fields = CustomFilter.fields_by_name(resource, saved.filterable)

    joiner =
      if filter.operator == "or",
        do: pgettext("between filter conditions", "or"),
        else: pgettext("between filter conditions", "and")

    filter
    |> CustomFilter.chips()
    |> Enum.map_join(" #{joiner} ", fn node ->
      %{
        node: node,
        resource: resource,
        fields: fields,
        labels: labels,
        records: saved.records,
        scope: scope,
        group: [],
        __changed__: nil
      }
      |> chip_words()
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()
      |> plain_text()
    end)
  end

  # The template's output is escaped HTML. Comments go first: with
  # `debug_heex_annotations` on, each holds a `>` that would end a tag match
  # early. Then the tags, then the entities are read back, `&amp;` last, so
  # text that held `&lt;` as written is not read as a tag.
  @doc false
  def plain_text(html) do
    html
    |> String.replace(~r/<!--.*?-->/s, " ")
    |> String.replace(~r/<[^>]*>/, " ")
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&#39;", "'")
    |> String.replace("&amp;", "&")
    |> String.split()
    |> Enum.join(" ")
  end

  @doc "The list's column labels, as drawn, by the field name a filter row holds."
  def column_labels(columns), do: Map.new(columns, &{QuickField.data_field(&1), Labels.field(&1)})

  @doc """
  What a filter does, in the words of its chips, with nothing to click: one
  badge for each of `filter`'s top-level rows and groups. `filterable` is
  the fields offered the reader, as `filterable:` names them.

  With `left_out?`, a note after the badges says the filter holds more
  than they show, and it is drawn alone when no badge is. Without it,
  nothing renders for a filter that filters by nothing.

  A record row's records are read here, as `filter_chips/1` reads them
  without `records`.
  """
  attr :filter, :any, required: true
  attr :left_out?, :boolean, default: false
  attr :resource, :atom, required: true
  attr :filterable, :list, default: nil
  attr :labels, :map, default: %{}
  attr :scope, :any, default: nil
  attr :rest, :global

  def filter_summary(assigns) do
    %{filter: filter, resource: resource, filterable: filterable, scope: scope} = assigns
    params = %URLParams{custom_filter: filter, filterable: filterable}
    chips = if filter, do: CustomFilter.chips(filter), else: []

    assigns =
      assign(assigns,
        chips: chips,
        any_of?: match?(%CustomFilter{operator: "or"}, filter) and length(chips) > 1,
        fields: CustomFilter.fields_by_name(resource, filterable),
        records: FilterRecords.held_by_field(resource, params, scope)
      )

    ~H"""
    <span
      :if={@chips != [] or @left_out?}
      class="inline-flex flex-wrap items-center gap-2"
      {@rest}
    >
      <span :if={@any_of?} class="text-sm opacity-70">
        {gettext("Any of:")}
      </span>
      <span
        :for={node <- @chips}
        class="badge badge-soft badge-primary h-auto max-w-full py-1"
        data-filter-chip={chip_name(node)}
      >
        <span class="min-w-0 break-words">
          <.chip_words
            node={node}
            resource={@resource}
            fields={@fields}
            labels={@labels}
            records={@records}
            scope={@scope}
          />
        </span>
      </span>
      <span :if={@left_out?} class="text-sm text-warning" data-filter-left-out>
        {gettext("Parts of this filter are left out.")}
      </span>
    </span>
    """
  end

  # The row a chip reads as: the node itself, or the one row of a group
  # holding one. A group of several has none.
  defp chip_leaf(%CustomFilter{children: [_ | _]} = group) do
    case CustomFilter.applied_leaves(group) do
      [leaf] -> leaf
      _several -> nil
    end
  end

  defp chip_leaf(%CustomFilter{} = row), do: row

  defp chip_name(node) do
    case chip_leaf(node) do
      nil -> "group"
      leaf -> leaf.field_name
    end
  end

  # A group of several says whether all or any of its rows must match.
  defp group_words(%CustomFilter{operator: operator} = group) do
    count = length(CustomFilter.applied_leaves(group))

    if operator == "or",
      do: ngettext("Any of %{count} condition", "Any of %{count} conditions", count),
      else: ngettext("All of %{count} condition", "All of %{count} conditions", count)
  end

  # What a chip says: its row's field, operator and value, or a group's count.
  attr :node, CustomFilter, required: true
  attr :resource, :atom, required: true
  attr :fields, :map, required: true
  attr :labels, :map, required: true
  attr :records, :map, default: %{}
  attr :scope, :any, default: nil
  slot :group, doc: "draws a group of several rows, in place of its words"

  defp chip_words(assigns) do
    leaf = chip_leaf(assigns.node)

    assigns =
      assign(assigns,
        leaf: leaf,
        label: leaf && leaf_label(leaf, assigns.labels, assigns.resource),
        field: leaf && assigns.fields[leaf.field_name]
      )

    ~H"""
    <%= cond do %>
      <% @leaf -> %>
        {@label}
        <.chip_value
          leaf={@leaf}
          field={@field && @field.field}
          filter_field={@field}
          records={@records[@leaf.field_name] || %{}}
          resource={(@field && @field.resource) || @resource}
          scope={@scope}
        />
      <% @group != [] -> %>
        {render_slot(@group, group_words(@node))}
      <% true -> %>
        {group_words(@node)}
    <% end %>
    """
  end

  # A group with one row reads as that row, and its ✕ removes the group.
  #
  # The ✕ is a button that names its node, and the list drops that node. A link
  # holding the rest of the filter would repeat the whole filter once per chip.
  #
  # The ✕ is named by the chip's own text, so a screen reader hears which filter
  # it removes. A long value wraps inside the chip.
  attr :node, CustomFilter, required: true
  attr :resource, :atom, required: true
  attr :fields, :map, required: true
  attr :labels, :map, required: true
  attr :records, :map, default: %{}
  attr :scope, :any, default: nil

  defp chip(assigns) do
    assigns = assign(assigns, id: "ash-quick-filter-chip-#{assigns.node.uuid}")

    ~H"""
    <span
      class="badge badge-lg badge-soft badge-primary h-auto min-h-8 max-w-full gap-1 py-1 pe-1"
      data-filter-chip={chip_name(@node)}
    >
      <span id={"#{@id}-text"} class="min-w-0 break-words">
        <.chip_words
          node={@node}
          resource={@resource}
          fields={@fields}
          labels={@labels}
          records={@records}
          scope={@scope}
        >
          <:group :let={words}>
            <button type="button" phx-click="open_custom_filter" class="hover:underline">
              {words}
            </button>
          </:group>
        </.chip_words>
      </span>
      <span id={"#{@id}-remove"} hidden>{gettext("Remove filter")}</span>
      <button
        type="button"
        phx-click="remove_filter_chip"
        phx-value-node={@node.uuid}
        class="btn btn-ghost btn-xs btn-circle shrink-0"
        aria-labelledby={"#{@id}-remove #{@id}-text"}
        data-remove-filter
      >
        <.icon name="hero-x-mark" class="w-3.5 h-3.5" />
      </button>
    </span>
    """
  end

  # "Price >", "Code starts with", "Brand › Name contains": the field's label
  # and its operator. A map row adds its key path: "Changes › price › to >",
  # "Changes › any key contains".
  defp leaf_label(%CustomFilter{field_name: name, operator: operator} = leaf, labels, resource),
    do:
      "#{field_label(leaf, FilterForm.field_label(name, labels, resource))} #{FilterForm.operator_phrase(operator)}"

  defp field_label(%CustomFilter{path: path}, label) when is_list(path),
    do: MapFilter.path_label(label, path)

  defp field_label(_leaf, label), do: label

  # The value is shown as `FieldValue` renders it for its field: Yes or No, an
  # enum's label, a timestamp in the list's zone. A column's widget is not used,
  # because a chip has no record. A value its type cannot cast is shown as
  # written.
  attr :leaf, CustomFilter, required: true
  attr :field, :any, required: true
  attr :filter_field, :any, default: nil
  attr :records, :map, default: %{}
  attr :resource, :atom, default: nil
  attr :scope, :any, default: nil

  # Operators without a value. The phrase is the whole chip.
  defp chip_value(%{leaf: %{operator: operator}} = assigns)
       when operator in ~w(is_nil is_not_nil has_key missing_key) do
    ~H""
  end

  # A record row names its records by label and hint, with a placeholder for one
  # the reader may not read.
  defp chip_value(%{filter_field: %FilterField{record?: true}, leaf: %{value: value}} = assigns) do
    ids = for id <- List.wrap(value), is_binary(id) and id != "", uniq: true, do: id

    names =
      Enum.map(ids, fn id ->
        %{label: label, hint: hint} = assigns.records[id] || FilterRecords.unavailable(id)
        FieldValue.label_with_hint(label, hint)
      end)

    assigns = assign(assigns, :names, names)

    assigns = assign(assigns, :text, Enum.join(assigns.names, ", "))

    ~H"""
    <span class="font-semibold" dir={FieldValue.text_dir(@text)}>{@text}</span>
    """
  end

  # A map row's value is shown as typed.
  defp chip_value(%{leaf: %{path: path}} = assigns) when is_list(path) do
    assigns = assign(assigns, :text, CustomFilter.as_written(assigns.leaf.value))

    ~H"""
    <span class="font-semibold" dir={FieldValue.text_dir(@text)}>{@text}</span>
    """
  end

  # Any Of, None Of and Has Any Of list their values. Numbers are separated by a
  # semicolon, because a comma is a digit separator in some locales.
  defp chip_value(
         %{field: %{type: type} = field, leaf: %{operator: operator, value: value}} = assigns
       )
       when not is_nil(type) do
    case CustomFilter.cast_row_value(
           field,
           operator,
           value,
           AshQuick.Scope.timezone(assigns.scope)
         ) do
      {:ok, cast} when cast not in [nil, []] ->
        items = if CustomFilter.value_shape(operator) == :list, do: cast, else: [cast]

        assigns =
          assigns
          |> assign(:items, items)
          |> assign(:separator, if(Enum.any?(items, &number?/1), do: "; ", else: ", "))

        ~H"""
        <span class="font-semibold"><span :for={{item, i} <- Enum.with_index(@items)}><span :if={i != 0}>{@separator}</span><FieldValue.field_value
          value={item}
          path={[]}
          ash_field={@field}
          resource={@resource}
          scope={@scope}
        /></span></span>
        """

      _ ->
        assigns |> assign(:field, nil) |> chip_value()
    end
  end

  defp chip_value(assigns) do
    assigns = assign(assigns, :text, CustomFilter.as_written(assigns.leaf.value))

    ~H"""
    <span class="font-semibold" dir={FieldValue.text_dir(@text)}>{@text}</span>
    """
  end

  defp number?(value), do: is_number(value) or is_struct(value, Decimal)
end
