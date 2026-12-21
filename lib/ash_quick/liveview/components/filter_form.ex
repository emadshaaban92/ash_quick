defmodule AshQuick.LiveView.Components.FilterForm do
  @moduledoc """
  The form a list builds its filter in, as a live component a page of your
  own can draw: to keep a filter under a name, or to choose the rows of a
  report.

      <.live_component
        module={AshQuick.LiveView.Components.FilterForm}
        id="order-filter"
        resource={MyApp.Shop.Order}
        scope={@scope}
        filter={@filter}
        on_apply={&send(self(), {:filter_applied, &1})}
      />

  The filter goes in and comes out as text: the text a list keeps in its
  link as `custom_filter`. So a filter built here opens a list filtered,
  `~p"/orders?\#{[custom_filter: filter]}"`, and a filter copied from a
  list's link can be edited here. Keep the text as it is, and do not read
  inside it. `AshQuick.FilterText` reads the kept text for a reader,
  joins filters and says what one does.

  When the visitor applies the form, `on_apply` is called in the page's
  process with the text, or with `nil` when no row has a value. A row with
  no value is left out of the text and stays in the form. A row whose
  value its field cannot take is named under the row, and `on_apply` is not
  called. Reset empties the rows and calls nothing.

  The form offers the fields a list of `resource` offers: every field of
  its own a filter can take, or those `filterable` names. A name the form
  cannot filter by is left out, with no error. A field the actor in
  `scope` may not see is not offered.

  The form checks the `filter` it opens with as a list checks a link. A row
  a list would refuse, such as one on a field the form does not offer to
  this actor, is left out, and the form says so above its buttons. Text
  that is not a filter opens one empty row, with the same message. So a
  filter kept by one visitor and opened by another holds only what this
  form offers the second visitor.

  ## Attributes

    * `id` — required, as for every live component.
    * `resource` — required. The resource the filter is over.
    * `scope` — required. The scope of the page, for the actor and the time
      zone a timestamp is typed in.
    * `on_apply` — required on a page of your own. A function of one
      argument, called with the applied filter as text, or `nil`.
    * `filter` — the filter the form opens with, as text, or `nil` for one
      empty row. The form reads it again only when it changes, so the rows
      being edited stay when the page renders for another reason.
    * `filterable` — the fields offered, in order. `nil` offers every
      field of the resource's own.
    * `action` — the read action whose field policies say what the actor
      sees, as `Ash.Resource.Info.action/2` gives it. `nil` is the primary
      read.
    * `labels` — a map from a field's name, as text, to the label the form
      shows for it. A field not in the map shows its own label.
    * `submit_label` — the text of the button that applies the form.
    * `close` — a path or a `Phoenix.LiveView.JS` command. When given, the
      form has a Cancel button that runs it.

  The form's element has the id `custom-filter-form`, so a page draws one
  at a time.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: AshQuick.Gettext
  import AshQuick.Components
  import AshQuick.LiveView.Components.RecordOption

  alias AshQuick.Labels
  alias AshQuick.LiveView.ActionErrors
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.Digits
  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.FilterField
  alias AshQuick.LiveView.FilterRecords
  alias AshQuick.LiveView.ListFilterGuard
  alias AshQuick.LiveView.LocalDatetime
  alias AshQuick.LiveView.MapFilter
  alias AshQuick.LiveView.Picker

  @datetime_types [Ash.Type.DateTime, Ash.Type.UtcDatetimeUsec, Ash.Type.UtcDatetime]
  @number_types [Ash.Type.Integer, Ash.Type.Decimal, Ash.Type.Float]

  attr :resource, :atom, required: true
  attr :action, :map, default: nil, doc: "the read the list runs"

  attr :filterable, :list,
    default: nil,
    doc:
      "the fields offered, in order, as `filterable:` names them, `:defaults` among them " <>
        "standing for the fields offered unsaid; `nil` for every field of the resource's " <>
        "own a filter can take"

  attr :scope, :map, required: true
  attr :close, :any, default: nil, doc: "a path or a `JS` command Cancel runs to close the modal"

  attr :labels, :map,
    default: %{},
    doc: "the list's column labels by field name, which name a field here as its column does"

  attr :filter, :string, default: nil, doc: "the filter to open with, as a link carries it"
  attr :on_apply, :any, default: nil, doc: "called with the applied filter as a link carries it"
  attr :submit_label, :string, default: nil

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex w-full">
      <.form
        id="custom-filter-form"
        for={%{}}
        phx-target={@myself}
        phx-change="update_filter"
        phx-submit="apply_filter"
        class="flex flex-col w-full"
      >
        <.render_custom_filter
          root={true}
          myself={@myself}
          group={@custom_filter}
          resource={@resource}
          fields={@fields}
          emptiable={@emptiable}
          labels={@labels}
          value_errors={@value_errors}
          timezone={@timezone}
          scope={@scope}
        />

        <p :if={@too_large?} id="custom-filter-too-large" role="alert" class="text-error text-sm pt-4">
          {ListFilterGuard.too_large_message()}
        </p>

        <p :if={@refused?} id="custom-filter-refused" role="alert" class="text-error text-sm pt-4">
          {gettext("Parts of that filter can't be used here, so they were left out.")}
        </p>

        <div class="flex w-full gap-2 pt-4 pb-1">
          <button type="submit" class="btn btn-primary flex-1">
            {@submit_label || gettext("Apply Filters")}
          </button>
          <AshQuick.LiveView.Components.FormView.cancel_link close={@close} />
          <button
            type="button"
            phx-click="reset"
            phx-target={@myself}
            class="btn btn-ghost text-error"
          >
            {gettext("Reset")}
          </button>
        </div>
      </.form>
    </div>
    """
  end

  defp render_custom_filter(assigns) do
    ~H"""
    <div class="space-y-1">
      <div class="flex items-center space-x-1">
        <select
          name={"operator-#{@group.uuid}"}
          class="select select-sm sm:w-auto"
          aria-label={gettext("Match")}
        >
          {Phoenix.HTML.Form.options_for_select(
            [{gettext("AND"), "and"}, {gettext("OR"), "or"}],
            @group.operator
          )}
        </select>
        <button
          :if={not @root}
          type="button"
          phx-click="remove_filter"
          phx-target={@myself}
          phx-value-uuid={@group.uuid}
          class="btn btn-error btn-sm btn-square"
          aria-label={gettext("Remove group")}
        >
          <.icon name="hero-x-mark" class="w-4 h-4" />
        </button>
      </div>

      <div class="ms-2 border-s-2 border-base-300 ps-4 space-y-1">
        <%= for {filter, _filter_index} <- Enum.with_index(@group.children) do %>
          <%= if CustomFilter.group?(filter) do %>
            <.render_custom_filter
              root={false}
              myself={@myself}
              group={filter}
              resource={@resource}
              fields={@fields}
              emptiable={@emptiable}
              labels={@labels}
              value_errors={@value_errors}
              timezone={@timezone}
              scope={@scope}
            />
          <% else %>
            <.filter_row
              filter={filter}
              resource={@resource}
              fields={@fields}
              emptiable={@emptiable}
              labels={@labels}
              field={field_for(@fields, filter.field_name)}
              error={@value_errors[filter.uuid]}
              timezone={@timezone}
              scope={@scope}
              myself={@myself}
            />
          <% end %>
        <% end %>

        <div :if={@fields != []} class="flex flex-wrap gap-1">
          <button
            phx-click="add_filter"
            type="button"
            phx-target={@myself}
            phx-value-uuid={@group.uuid}
            phx-value-nested="false"
            class="btn btn-success btn-sm"
          >
            <.icon name="hero-plus" class="w-4 h-4" /> {pgettext("query builder", "Filter")}
          </button>
          <button
            phx-click="add_filter"
            type="button"
            phx-target={@myself}
            phx-value-uuid={@group.uuid}
            phx-value-nested="true"
            class="btn btn-success btn-sm"
          >
            <.icon name="hero-plus" class="w-4 h-4" /> {gettext("Group")}
          </button>
        </div>
      </div>
    </div>
    """
  end

  # One row: its field, operator and value, and the error under it. `field` is
  # the offered `FilterField`, or `nil`. A map row also has a key path, typed
  # with dots (`price.to`) or left blank to search every value.
  defp filter_row(assigns) do
    ~H"""
    <%!-- The field and operator take fixed widths from `sm` up, so the
    values of a group's rows start at one edge and their ✕s line up. Items
    align at the top: a picker holding tags grows downwards, and the row's
    selects stay level with its first line. --%>
    <div class="flex flex-col sm:flex-row sm:items-start gap-1">
      <select
        name={"field_name-#{@filter.uuid}"}
        class="select select-sm sm:w-44 sm:shrink-0"
        aria-label={gettext("Field")}
      >
        {Phoenix.HTML.Form.options_for_select(
          field_options(@fields, @filter.field_name, @labels, @resource),
          @filter.field_name
        )}
      </select>
      <input
        :if={is_list(@filter.path)}
        type="text"
        name={"path-#{@filter.uuid}"}
        value={MapFilter.path_text(@filter.path)}
        placeholder={gettext("Any key")}
        aria-label={gettext("Key")}
        dir="auto"
        autocomplete="off"
        spellcheck="false"
        class="input input-sm sm:w-40"
        data-filter-key
      />
      <div class="flex min-w-0 flex-1 items-start gap-1">
        <select
          name={"operator-#{@filter.uuid}"}
          class="select select-sm w-auto sm:w-36 shrink-0"
          aria-label={gettext("Operator")}
        >
          {Phoenix.HTML.Form.options_for_select(
            operator_options(@field, @filter.operator, @emptiable),
            @filter.operator
          )}
        </select>
        <.filter_value
          filter={@filter}
          field={@field && @field.field}
          filter_field={@field}
          resource={(@field && @field.resource) || @resource}
          error={@error}
          timezone={@timezone}
          scope={@scope}
        />

        <button
          phx-click="remove_filter"
          type="button"
          phx-target={@myself}
          phx-value-uuid={@filter.uuid}
          class="btn btn-error btn-sm btn-square"
          aria-label={gettext("Remove filter")}
        >
          <.icon name="hero-x-mark" class="w-4 h-4" />
        </button>
      </div>
    </div>
    <div :if={@error} id={"value-error-#{@filter.uuid}"}>
      <.error class="mt-0">{@error}</.error>
    </div>
    """
  end

  # Whether the field has a fixed set of values cannot be asked in a guard, so
  # it is asked once here.
  defp filter_value(%{field: field} = assigns) when not is_map_key(assigns, :choice) do
    assigns |> assign(:choice, EnumOptions.kind(field)) |> filter_value()
  end

  # Operators without a value. The space keeps the row's ✕ in line with the
  # other rows.
  defp filter_value(%{filter: %{operator: operator}} = assigns)
       when operator in ~w(is_nil is_not_nil has_key missing_key) do
    ~H"""
    <span class="flex-1"></span>
    """
  end

  # A record row picks related records, as tags or one for Equals and Not
  # Equal. They are searched through the destination's lookup action, like a
  # relationship picker.
  defp filter_value(
         %{filter: %{operator: operator}, filter_field: %FilterField{record?: true} = offered} =
           assigns
       )
       when operator in ~w(in not_in equals not_equals) do
    scope = assigns.scope

    assigns
    |> assign(
      records: true,
      mode: if(operator in ~w(equals not_equals), do: :single, else: :tags),
      search: &FilterRecords.search(offered, &1, scope),
      resolve: &FilterRecords.resolve(offered, &1, scope)
    )
    |> values_picker()
  end

  # Any Of, None Of and Has Any Of on a fixed set pick values as tags, searched
  # by label.
  defp filter_value(%{filter: %{operator: operator}, choice: choice} = assigns)
       when (operator in ~w(in not_in) and choice == :single) or
              (operator == "has_any" and choice == :array) do
    %{filter: filter, field: field, resource: resource} = assigns
    {options, labels} = value_choices(field, resource, held_values(filter.value))

    assigns
    |> assign(
      records: false,
      mode: :tags,
      search: fn text -> options |> EnumOptions.search(text) |> Enum.map(&value_option/1) end,
      resolve: fn values ->
        Enum.map(values, &%{value: &1, label: labels[&1] || held_label(field, &1, resource)})
      end
    )
    |> values_picker()
  end

  # Any Of, None Of or Has Any Of on a field without a fixed set (only from a
  # link): values typed in, separated by commas.
  defp filter_value(%{filter: %{operator: operator}} = assigns)
       when operator in ~w(in not_in has_any) do
    ~H"""
    <input
      type="text"
      name={"value-#{@filter.uuid}"}
      value={typed_list(@filter.value, @field, @timezone)}
      class={["input input-sm min-w-0 flex-1", @error && "input-error", number_class(@field)]}
      aria-label={gettext("Value")}
      {number_dir(@field)}
      {invalid_attrs(@filter, @error)}
    />
    """
  end

  # On Day names a whole day in the list's time zone.
  defp filter_value(%{filter: %{operator: "on"}} = assigns), do: date_input(assigns)

  defp filter_value(%{field: %{type: t}} = assigns)
       when t in @datetime_types do
    ~H"""
    <input
      type="datetime-local"
      name={"value-#{@filter.uuid}"}
      value={LocalDatetime.to_local(@filter.value, @timezone)}
      step="1"
      class={["input input-sm min-w-0 flex-1", @error && "input-error"]}
      aria-label={gettext("Value")}
      {invalid_attrs(@filter, @error)}
    />
    """
  end

  defp filter_value(%{field: %{type: Ash.Type.Date}} = assigns), do: date_input(assigns)

  defp filter_value(%{field: %{type: Ash.Type.Boolean}} = assigns) do
    ~H"""
    <select
      name={"value-#{@filter.uuid}"}
      class={["select select-sm min-w-0 flex-1", @error && "select-error"]}
      aria-label={gettext("Value")}
      {invalid_attrs(@filter, @error)}
    >
      {Phoenix.HTML.Form.options_for_select(
        [{"", nil}, {gettext("Yes"), true}, {gettext("No"), false}],
        @filter.value
      )}
    </select>
    """
  end

  # A value picked from a fixed set. A plain atom is typed in, below.
  defp filter_value(%{choice: :single} = assigns) do
    assigns =
      assign(assigns, :options, [{"", nil} | EnumOptions.options(assigns.field, assigns.resource)])

    ~H"""
    <select
      name={"value-#{@filter.uuid}"}
      class={["select select-sm min-w-0 flex-1", @error && "select-error"]}
      aria-label={gettext("Value")}
      {invalid_attrs(@filter, @error)}
    >
      {Phoenix.HTML.Form.options_for_select(@options, @filter.value)}
    </select>
    """
  end

  # Any other field, and a row on a field this form does not offer. A link can
  # give it a list, shown like Any Of's typed values.
  #
  # A number is typed as text, so Arabic digits and a decimal comma reach
  # `hold/4`. A phone shows its number keyboard when the value cannot be
  # negative.
  defp filter_value(assigns) do
    assigns = assign(assigns, :inputmode, number_inputmode(assigns.field))

    ~H"""
    <input
      type="text"
      inputmode={@inputmode}
      name={"value-#{@filter.uuid}"}
      value={typed_list(@filter.value, @field, @timezone)}
      class={["input input-sm min-w-0 flex-1", @error && "input-error", number_class(@field)]}
      aria-label={gettext("Value")}
      {number_dir(@field)}
      {invalid_attrs(@filter, @error)}
    />
    """
  end

  # The box has the height of the row's selects while its tags fit one line, and
  # grows as they wrap.
  @picker_classes %{
    box: "input w-full h-auto min-h-(--size) flex items-center gap-1 py-0.5 cursor-text",
    tag: "badge badge-primary badge-sm h-auto min-h-5 py-0 max-w-full whitespace-normal gap-1"
  }

  # The picker of an Any Of, None Of or Has Any Of row, or of a record row's
  # Equals or Not Equal. As tags it posts `value-<uuid>[values][]`, or only
  # `value-<uuid>[values_empty_selection]` once the last value is removed; for
  # one record, `value-<uuid>[values]`. Its id includes the field and the mode,
  # so a row moved to another field or mode gets a fresh picker.
  defp values_picker(assigns) do
    %{filter: filter} = assigns

    assigns =
      assign(assigns,
        picker_id: picker_id(filter, assigns.mode),
        picker_classes: @picker_classes,
        picker_field:
          to_form(%{"values" => held_values(filter.value)}, as: "value-#{filter.uuid}")[:values]
      )

    ~H"""
    <div class="min-w-0 flex-1">
      <.live_component
        module={Picker}
        id={@picker_id}
        field={@picker_field}
        mode={@mode}
        clearable={@mode == :single}
        size={:sm}
        class={@picker_classes}
        search={@search}
        resolve={@resolve}
        aria_label={gettext("Value")}
        describedby={[@error && "value-error-#{@filter.uuid}"]}
        invalid={not is_nil(@error)}
      >
        <:option :let={option} :if={@records}><.record_option option={option} /></:option>
        <:tag :let={option} :if={@records}><.record_tag option={option} /></:tag>
      </.live_component>
    </div>
    """
  end

  defp value_option({label, value}), do: %{value: value, label: label}

  # iOS's number keyboard has no minus key, so it is only asked for when the
  # field's constraints keep it at zero or above.
  @doc false
  def number_inputmode(%{type: type} = field) when type in @number_types do
    if non_negative?(Map.get(field, :constraints) || []),
      do: if(type == Ash.Type.Integer, do: "numeric", else: "decimal")
  end

  def number_inputmode(_field), do: nil

  # A number is typed left to right on a right-to-left page too, as in
  # `AshQuick.LiveView.FormInputs`.
  defp number_dir(%{type: type}) when type in @number_types, do: [dir: "ltr"]
  defp number_dir(_field), do: []

  defp number_class(%{type: type}) when type in @number_types, do: "rtl:text-right"
  defp number_class(_field), do: nil

  defp non_negative?(constraints) do
    case constraints[:min] do
      %Decimal{} = min -> not Decimal.negative?(min)
      min when is_number(min) -> min >= 0
      _none -> false
    end
  end

  defp date_input(assigns) do
    ~H"""
    <input
      type="date"
      name={"value-#{@filter.uuid}"}
      value={@filter.value}
      class={["input input-sm min-w-0 flex-1", @error && "input-error"]}
      aria-label={gettext("Value")}
      {invalid_attrs(@filter, @error)}
    />
    """
  end

  # A value as a text input shows it: a list joined by commas, a timestamp in
  # the list's zone. `Phoenix.HTML` would read a list as iodata.
  defp typed_list(nil, _field, _timezone), do: nil

  defp typed_list(values, field, timezone) when is_list(values),
    do: values |> Enum.map(&typed_list(&1, field, timezone)) |> CustomFilter.as_written()

  defp typed_list(value, %{type: type}, timezone) when type in @datetime_types,
    do: LocalDatetime.to_local(value, timezone)

  defp typed_list(value, _field, _timezone), do: CustomFilter.as_written(value)

  # Ties a value's input to the error under its row, for a screen reader.
  defp invalid_attrs(_filter, nil), do: []

  defp invalid_attrs(filter, _error),
    do: ["aria-invalid": "true", "aria-describedby": "value-error-#{filter.uuid}"]

  # The picker's id, from the row and its field. A dot in a field path would
  # read as a class in a CSS selector, so it becomes dashes.
  defp picker_id(%CustomFilter{uuid: uuid, field_name: name}, mode),
    do: "filter-values-#{uuid}-#{String.replace(to_string(name), ".", "--")}-#{mode}"

  # The values a row holds, as tags. A link can hold one bare value, blanks or
  # duplicates.
  defp held_values(value),
    do: value |> List.wrap() |> Enum.reject(&(&1 in [nil, "", []])) |> Enum.uniq()

  # The values `field` offers as `{label, value}` options, and a label for each
  # offered and `held` value. A value is the string the row and the URL hold. A
  # held value outside the set is labelled too, so its tag can be removed.
  #
  # Values with the same label also show their value.
  defp value_choices(field, resource, held) do
    options =
      field
      |> EnumOptions.options(resource)
      |> Enum.map(fn {label, value} -> {label, to_string(value)} end)
      |> distinct_labels([])

    offered = Map.new(options, fn {label, value} -> {value, label} end)
    taken = options |> Enum.map(&elem(&1, 0)) |> MapSet.new()

    labels =
      held
      |> Enum.reject(&Map.has_key?(offered, &1))
      |> Enum.map(&{held_label(field, &1, resource), &1})
      |> distinct_labels(taken)
      |> Map.new(fn {label, value} -> {value, label} end)
      |> Map.merge(offered)

    {options, labels}
  end

  # A label used twice in `pairs`, or already in `taken`, gets its value added.
  defp distinct_labels(pairs, taken) do
    counts = Enum.frequencies_by(pairs, &elem(&1, 0))

    Enum.map(pairs, fn {label, value} ->
      if counts[label] > 1 or label in taken,
        do: {"#{label} (#{CustomFilter.as_written(value)})", value},
        else: {label, value}
    end)
  end

  defp held_label(field, value, resource) when is_binary(value) or is_atom(value),
    do: EnumOptions.label(field, value, resource)

  defp held_label(_field, value, _resource), do: CustomFilter.as_written(value)

  @impl true
  def update(assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign_new(:custom_filter, fn -> nil end)
      |> assign_new(:on_apply, fn -> nil end)
      |> assign_new(:submit_label, fn -> nil end)
      |> assign_new(:labels, fn -> %{} end)
      |> assign_new(:close, fn -> nil end)
      |> assign_new(:action, fn -> nil end)
      |> assign_new(:filterable, fn -> nil end)
      # The time zone a timestamp is typed in.
      |> assign(:timezone, AshQuick.Scope.timezone(assigns[:scope] || socket.assigns[:scope]))
      |> assign_new(:value_errors, fn -> %{} end)
      |> assign_new(:too_large?, fn -> false end)
      |> assign_new(:refused?, fn -> false end)
      |> assign_fields()
      |> read_text(assigns)
      |> maybe_assign_new_filter()
      |> canonical_record_ids()

    {:ok, socket}
  end

  # Read only when the text changes: the page can render again for any reason
  # while rows are being edited, and reading it then would undo them.
  #
  # The text can be a filter kept by another visitor, or for a list that
  # offers other fields. A row a list would refuse is dropped here as a list
  # drops it, so the form never hands back a filter a list ignores.
  defp read_text(socket, %{filter: text}) do
    if socket.assigns[:read_text] == {text} do
      socket
    else
      {filter, refused?} = checked_filter(socket, text)
      assign(socket, read_text: {text}, custom_filter: filter, refused?: refused?)
    end
  end

  defp read_text(socket, _assigns), do: socket

  defp checked_filter(_socket, text) when text in [nil, ""], do: {nil, false}

  defp checked_filter(socket, text) do
    %{resource: resource, filterable: filterable, action: action, scope: scope} = socket.assigns

    case ListFilterGuard.read_text(text, resource, filterable, action, scope) do
      {filter, refused?} -> {filter, refused?}
      _no_filter -> {nil, true}
    end
  end

  defp maybe_assign_new_filter(%{assigns: %{custom_filter: nil}} = socket) do
    socket
    |> assign(
      :custom_filter,
      %CustomFilter{
        operator: "and",
        uuid: Ash.UUID.generate(),
        children:
          case first_leaf(socket.assigns.fields) do
            nil -> []
            leaf -> [CustomFilter.new_leaf(leaf)]
          end
      }
    )
  end

  defp maybe_assign_new_filter(socket), do: socket

  # A link can write a record id in another form, such as a UUID in capitals.
  # The picker compares options by value, so the record a search offers would
  # not match the one the row holds, and picking it would hold it twice. So each
  # id is cast by its key's type. One that does not cast is kept as written.
  defp canonical_record_ids(%{assigns: %{custom_filter: %CustomFilter{} = filter}} = socket) do
    fields = socket.assigns.fields

    canonical =
      filter
      |> CustomFilter.leaves()
      |> Enum.reduce(filter, fn row, filter ->
        with %CustomFilter{operator: operator, value: value, uuid: uuid}
             when operator in ~w(in not_in equals not_equals) <- row,
             %FilterField{record?: true, field: key} <- field_for(fields, row.field_name),
             ids when ids != value <- canonical_ids(key, value, operator) do
          CustomFilter.update_filter(filter, uuid, :value, ids)
        else
          _ -> filter
        end
      end)

    if canonical == filter, do: socket, else: assign(socket, :custom_filter, canonical)
  end

  defp canonical_record_ids(socket), do: socket

  defp canonical_ids(key, id, operator)
       when operator in ~w(equals not_equals) and is_binary(id),
       do: key |> canonical_ids([id]) |> hd()

  defp canonical_ids(key, ids, _operator), do: canonical_ids(key, ids)

  defp canonical_ids(key, ids) when is_list(ids) do
    ids
    |> Enum.map(fn id ->
      case is_binary(id) && CustomFilter.cast_value(key, id) do
        {:ok, cast} when not is_nil(cast) -> to_string(cast)
        _ -> id
      end
    end)
    |> Enum.uniq()
  end

  defp canonical_ids(key, id) when is_binary(id), do: canonical_ids(key, [id])
  defp canonical_ids(_key, value), do: value

  @impl true
  def handle_event("add_filter", %{"uuid" => uuid, "nested" => nested}, socket) do
    # No field to start a row on. The buttons are not drawn then, so the event
    # is stale or sent by hand.
    case first_leaf(socket.assigns.fields) do
      nil ->
        {:noreply, socket}

      leaf ->
        custom_filter = CustomFilter.add_filter(socket.assigns.custom_filter, uuid, nested, leaf)
        {:noreply, assign(socket, :custom_filter, custom_filter)}
    end
  end

  def handle_event("remove_filter", %{"uuid" => uuid}, socket) do
    # A group is removed with its rows and their errors.
    removed =
      case CustomFilter.find(socket.assigns.custom_filter, uuid) do
        nil -> [uuid]
        node -> [uuid | node |> CustomFilter.leaves() |> Enum.map(& &1.uuid)]
      end

    custom_filter =
      CustomFilter.remove_filter(
        socket.assigns.custom_filter,
        uuid
      )

    {:noreply, socket |> assign(:custom_filter, custom_filter) |> forget_errors(removed)}
  end

  def handle_event(
        "update_filter",
        %{"_target" => ["operator-" <> uuid]} = params,
        socket
      ) do
    operator = params["operator-" <> uuid]

    # A row keeps its value when the new operator takes the same kind of value.
    custom_filter =
      case CustomFilter.find(socket.assigns.custom_filter, uuid) do
        # A row is a node without children, `children: []` included.
        %CustomFilter{children: children, operator: from, value: value}
        when children in [nil, []] ->
          socket.assigns.custom_filter
          |> CustomFilter.update_filter(uuid, :operator, operator)
          |> CustomFilter.update_filter(
            uuid,
            :value,
            CustomFilter.reshape_value(value, from, operator)
          )

        _ ->
          CustomFilter.update_filter(socket.assigns.custom_filter, uuid, :operator, operator)
      end

    {:noreply, socket |> assign(:custom_filter, custom_filter) |> forget_error(uuid)}
  end

  def handle_event(
        "update_filter",
        %{"_target" => ["field_name-" <> uuid]} = params,
        socket
      ) do
    field_name = params["field_name-" <> uuid]

    # A field this form does not offer is ignored.
    case field_for(socket.assigns.fields, field_name) do
      nil ->
        {:noreply, socket}

      %FilterField{} = offered ->
        custom_filter =
          socket.assigns.custom_filter
          |> CustomFilter.update_filter(uuid, :field_name, field_name)
          |> CustomFilter.update_filter(
            uuid,
            :operator,
            first_operator(offered)
          )
          |> CustomFilter.update_filter(uuid, :value, "")
          |> CustomFilter.update_filter(uuid, :path, start_path(offered))

        {:noreply, socket |> assign(:custom_filter, custom_filter) |> forget_error(uuid)}
    end
  end

  def handle_event(
        "update_filter",
        %{"_target" => ["value-" <> uuid]} = params,
        socket
      ) do
    {:noreply, put_value(socket, uuid, params["value-" <> uuid])}
  end

  # A map row's key path, typed with dots. Any other row has no such input, so
  # the event is ignored.
  def handle_event(
        "update_filter",
        %{"_target" => ["path-" <> uuid]} = params,
        socket
      ) do
    case CustomFilter.find(socket.assigns.custom_filter, uuid) do
      %CustomFilter{path: path} when is_list(path) ->
        path = MapFilter.parse_path(params["path-" <> uuid])

        custom_filter =
          CustomFilter.update_filter(socket.assigns.custom_filter, uuid, :path, path)

        {:noreply, socket |> assign(:custom_filter, custom_filter) |> forget_error(uuid)}

      _ ->
        {:noreply, socket}
    end
  end

  # A row's picker posts `value-<uuid>[values][]`, or only its
  # `[values_empty_selection]` marker once the last value is removed.
  def handle_event(
        "update_filter",
        %{"_target" => ["value-" <> uuid, _input]} = params,
        socket
      ) do
    picked =
      case params["value-" <> uuid] do
        %{"values" => values} -> values
        _emptied -> []
      end

    {:noreply, put_value(socket, uuid, picked)}
  end

  # Nothing is applied while a row has a value its field cannot cast. The error
  # is shown under that row.
  #
  # Rows without a value are left out of the applied filter. A filter over the
  # size limits is not applied either, and the form says so.
  def handle_event("apply_filter", _, socket) do
    socket = assign(socket, :refused?, false)
    %{custom_filter: custom_filter, fields: fields} = socket.assigns
    errors = value_errors(custom_filter, fields, socket.assigns.timezone)
    custom_filter = CustomFilter.with_currencies(custom_filter, fields)
    applied = CustomFilter.applied_only(custom_filter)

    cond do
      errors != %{} ->
        {:noreply, assign(socket, value_errors: errors, too_large?: false)}

      applied && not CustomFilter.within_bounds?(applied) ->
        {:noreply, assign(socket, value_errors: errors, too_large?: true)}

      true ->
        notify(socket, applied || :none)

        {:noreply,
         assign(socket, custom_filter: custom_filter, value_errors: errors, too_large?: false)}
    end
  end

  def handle_event("reset", _, %{assigns: %{on_apply: on_apply}} = socket)
      when is_function(on_apply, 1) do
    {:noreply,
     socket
     |> assign(custom_filter: nil, value_errors: %{}, too_large?: false, refused?: false)
     |> maybe_assign_new_filter()}
  end

  def handle_event("reset", _, socket) do
    notify_parent(nil)
    {:noreply, assign(socket, :value_errors, %{})}
  end

  defp put_value(socket, uuid, value) do
    value = held_value(socket, uuid, value)
    custom_filter = CustomFilter.update_filter(socket.assigns.custom_filter, uuid, :value, value)

    socket |> assign(:custom_filter, custom_filter) |> forget_error(uuid)
  end

  # An error is removed once its row is edited.
  defp forget_error(socket, uuid), do: forget_errors(socket, [uuid])

  defp forget_errors(socket, uuids),
    do: assign(socket, :value_errors, Map.drop(socket.assigns.value_errors, uuids))

  # Each row whose value its field's type cannot cast, by uuid, with its
  # message. Checked with `Ash.Type.coerce/3`, which Ash uses for filter values.
  #
  # A row without a value is not checked. Nor is a row on a field the form does
  # not offer.
  #
  # A map row that asks for a key without naming one is refused too.
  defp value_errors(filter, fields, timezone) do
    for %CustomFilter{uuid: uuid, field_name: name, operator: operator, value: value} = row <-
          CustomFilter.applied_leaves(filter),
        %FilterField{field: field} <- [field_for(fields, name)],
        message = MapFilter.row_error(row) || cast_error(field, operator, value, timezone),
        not is_nil(message),
        into: %{},
        do: {uuid, message}
  end

  defp cast_error(field, operator, value, timezone) do
    case CustomFilter.cast_row_value(field, operator, value, timezone) do
      {:ok, _} -> nil
      {:error, error} -> error_message(error)
    end
  end

  # Worded and translated like a form field's error. A message passed on from
  # another library (AshMoney passes ex_money's) cannot be translated and can
  # quote the value, so it becomes a plain "is invalid".
  defp error_message(error) do
    {message, vars} =
      case error do
        message when is_binary(message) -> {message, []}
        [_ | _] = keyword -> keyword_message(keyword)
        %{message: message, vars: vars} when is_binary(message) -> {message, vars || []}
        error when is_exception(error) -> {Exception.message(error), []}
        _ -> {"is invalid", []}
      end

    ActionErrors.translate(message, Enum.reject(vars, &match?({:message, _}, &1)))
  end

  defp keyword_message(keyword) do
    if Keyword.has_key?(keyword, :exception),
      do: {"is invalid", []},
      else: {Keyword.get(keyword, :message, "is invalid"), keyword}
  end

  # The offered field a row names, or `nil` for one the form does not offer.
  defp field_for(fields, name), do: Enum.find(fields, &(&1.name == name))

  # A timestamp is typed in the list's zone and held as a UTC instant. See
  # `AshQuick.LiveView.LocalDatetime`. On Day holds its date as typed.
  defp held_value(socket, uuid, value) do
    case CustomFilter.find(socket.assigns.custom_filter, uuid) do
      %CustomFilter{field_name: name, operator: operator} ->
        field =
          with %FilterField{field: field} <- field_for(socket.assigns.fields, name), do: field

        hold(CustomFilter.value_shape(operator), field, value, socket.assigns.timezone)

      nil ->
        value
    end
  end

  # The tags picker sends a list (`[]` when empty). The text input sends one
  # string, split at each comma, the Arabic `،` included.
  defp hold(:list, field, value, timezone) when is_binary(value) do
    value
    |> String.split([",", "،"])
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map(&hold(:scalar, field, &1, timezone))
  end

  defp hold(:list, _field, value, _timezone), do: List.wrap(value)

  defp hold(:scalar, %{type: type}, value, timezone) when type in @datetime_types,
    do: LocalDatetime.to_utc(value, timezone)

  defp hold(:scalar, %{type: type}, value, _timezone)
       when type in @number_types and is_binary(value),
       do: typed_number(value, type)

  # A `Money` amount, with or without a currency, is normalized like a number:
  # `USD ١٠` becomes `USD 10`, and `١٠٫٥` or `10,5` becomes `10.5`.
  defp hold(:scalar, field, value, _timezone) when is_binary(value) do
    if CustomFilter.money?(field),
      do: typed_number(value, Ash.Type.Decimal),
      else: value
  end

  defp hold(_shape, _field, value, _timezone), do: value

  # Normalizes a typed number (`Digits.normalize/1`). On a fraction field a
  # decimal comma becomes a point, when it is the only separator and is not
  # followed by exactly three digits: `1,000` is left as typed.
  @doc false
  def typed_number(value, type) do
    value = value |> String.trim() |> Digits.normalize()

    if type != Ash.Type.Integer and Regex.match?(~r/\A-?\d+,(\d{1,2}|\d{4,})\z/, value),
      do: String.replace(value, ",", "."),
      else: value
  end

  # Computed only when its inputs change, because a field policy check runs
  # against the actor.
  defp assign_fields(socket) do
    if Enum.any?([:resource, :filterable, :action, :scope], &changed?(socket, &1)) do
      %{resource: resource, filterable: filterable, action: action, scope: scope} =
        socket.assigns

      # Without the list's read action, field policies are checked against the
      # primary read.
      action = action || Ash.Resource.Info.primary_action(resource, :read)
      fields = CustomFilter.offered_fields(resource, filterable, action, scope)

      socket
      |> assign(:fields, fields)
      |> assign(:emptiable, emptiable(fields, action, scope))
    else
      socket
    end
  end

  # The fields that offer Is Empty and Is Not Empty: ones that can be empty and
  # that the actor sees on every row. Ash reads a hidden field as `nil`, so Is
  # Empty would match rows whose value is only hidden.
  defp emptiable(fields, action, scope) do
    fields
    |> Enum.filter(&emptiable?/1)
    |> CustomFilter.visible(action, scope, filter_is: false)
    |> MapSet.new(& &1.name)
  end

  # A row can name a field this form does not offer. The select shows it as a
  # disabled option, so the row's field is shown and not the first offered one.
  defp field_options(fields, field_name, labels, resource) do
    options = Enum.map(fields, &{field_label(&1.name, labels, resource), &1.name})

    if is_binary(field_name) and not Enum.any?(options, &(elem(&1, 1) == field_name)),
      do: [
        [key: field_label(field_name, labels, resource), value: field_name, disabled: true]
        | options
      ],
      else: options
  end

  @doc false
  # What a field of `resource` is called, here and on the list's chips: its
  # column's label when the list shows one, and otherwise the label the resource
  # declares for it or its humanized name. A field reached through a
  # relationship reads as both, "Brand › Name", whatever its column is called:
  # a column through `brand` is often labelled by the field alone, which would
  # read as one of the list's own.
  def field_label(name, labels, resource \\ nil)

  def field_label(name, labels, resource) when is_binary(name) do
    cond do
      FilterField.path?(name) -> FilterField.path_label(name, resource)
      label = labels[name] -> label
      true -> name |> FilterField.known_atom() |> Labels.name(resource)
    end
  end

  def field_label(name, labels, resource), do: field_label(to_string(name), labels, resource)

  # A new row starts on the first offered field.
  defp first_leaf([%FilterField{name: name} = first | _]),
    do: %{field_name: name, operator: first_operator(first), path: start_path(first)}

  defp first_leaf([]), do: nil

  # The key path a new row starts with: `[]` on a map, `nil` on any other field.
  defp start_path(field), do: if(CustomFilter.map_field?(field), do: [])

  # Is Empty is never the first operator.
  defp first_operator(%FilterField{} = field), do: field |> filter_operators() |> List.first()

  @doc false
  def operator_label("equals"), do: "="
  def operator_label("not_equals"), do: "!="
  def operator_label("gt"), do: ">"
  def operator_label("gte"), do: ">="
  def operator_label("lt"), do: "<"
  def operator_label("lte"), do: "<="
  def operator_label("contains"), do: gettext("Contains")
  def operator_label("not_contains"), do: gettext("Not Contains")
  def operator_label("starts_with"), do: gettext("Starts With")
  def operator_label("ends_with"), do: gettext("Ends With")
  def operator_label("in"), do: gettext("Any Of")
  def operator_label("not_in"), do: gettext("None Of")
  def operator_label("has_any"), do: gettext("Has Any Of")
  def operator_label("on"), do: gettext("On Day")
  def operator_label("is_nil"), do: gettext("Is Empty")
  def operator_label("is_not_nil"), do: gettext("Is Not Empty")
  def operator_label("has_key"), do: gettext("Key Exists")
  def operator_label("missing_key"), do: gettext("Key Missing")
  def operator_label(operator), do: operator

  @doc false
  # What `operator` reads as in the middle of a chip's sentence ("Code starts
  # with A"), where the form's title case would read oddly.
  def operator_phrase("contains"), do: gettext("contains")
  def operator_phrase("not_contains"), do: gettext("does not contain")
  def operator_phrase("starts_with"), do: gettext("starts with")
  def operator_phrase("ends_with"), do: gettext("ends with")
  def operator_phrase("in"), do: gettext("is any of")
  def operator_phrase("not_in"), do: gettext("is none of")
  def operator_phrase("has_any"), do: gettext("has any of")
  def operator_phrase("on"), do: pgettext("filter chip", "on")
  def operator_phrase("is_nil"), do: gettext("is empty")
  def operator_phrase("is_not_nil"), do: gettext("is not empty")
  def operator_phrase("has_key"), do: gettext("exists")
  def operator_phrase("missing_key"), do: gettext("is missing")
  def operator_phrase(operator), do: operator_label(operator)

  @equality ~w(equals not_equals)
  @comparisons ~w(gt gte lt lte)
  @emptiness ~w(is_nil is_not_nil)

  # The operators a row on `field` offers, with labels. The row's own operator
  # is added when the field does not offer it, so the select shows it.
  defp operator_options(field, operator, emptiable) do
    operators = field_operators(field, emptiable)

    operators =
      if is_binary(operator) and operator not in operators,
        do: operators ++ [operator],
        else: operators

    Enum.map(operators, &{operator_label(&1), &1})
  end

  # Is Empty is offered when the field can be empty and the actor sees it on
  # every row.
  defp field_operators(nil, _emptiable), do: []

  defp field_operators(%FilterField{name: name, field: field} = offered, emptiable) do
    operators = filter_operators(offered)

    if operators != [] and name in emptiable,
      do: operators ++ emptiness(field),
      else: operators
  end

  # A record row asks whether its relationship holds the record picked, any of
  # the records picked, or none of them; any other row compares its field.
  defp filter_operators(%FilterField{record?: true} = field),
    do: CustomFilter.record_operators(field) -- @emptiness

  defp filter_operators(%FilterField{field: field}), do: base_operators(field)

  # A map is asked whether a key exists, not whether it is empty.
  defp emptiness(field) do
    if MapFilter.map_type?(field.type), do: MapFilter.key_operators(), else: @emptiness
  end

  # A field with a fixed set compares by equality, Any Of or None Of. A list
  # of such values uses Has Any Of. Anything else depends on its type.
  defp base_operators(field) do
    case EnumOptions.kind(field) do
      :single -> @equality ++ ["in", "not_in"]
      :array -> ["has_any"]
      nil -> type_operators(field)
    end
  end

  @doc false
  # Every operator a row on `field` can offer. A test checks that
  # `CustomFilter.readable?/1` reads all of them.
  def offered_operators(field) do
    case base_operators(field) do
      [] -> []
      operators -> operators ++ emptiness(field)
    end
  end

  @doc false
  # The operators a record row on `field` offers. `CellFilter` asks here, so a
  # cell offers Is Empty exactly where the form's row does.
  def record_operators(%FilterField{record?: true, name: name} = field),
    do: field_operators(field, if(emptiable?(field), do: [name], else: []))

  # A field through a belongs_to that may be unset can be empty. A map can lack
  # any key.
  #
  # A record row can be empty through a to-many hop, or through a belongs_to
  # that may be unset.
  defp emptiable?(%FilterField{record?: true, hops: hops}),
    do: Enum.any?(hops, &(&1.type != :belongs_to or &1.allow_nil?))

  defp emptiable?(%FilterField{relationship: %{allow_nil?: true}}), do: true

  defp emptiable?(%FilterField{field: field}),
    do: MapFilter.map_type?(field.type) or nullable?(field)

  # A count, an `exists` and an aggregate with a `default` are never `nil`. Any
  # other aggregate can be. A list can be empty even when it is never `nil`.
  defp nullable?(%Ash.Resource.Aggregate{kind: kind}) when kind in [:count, :exists], do: false
  defp nullable?(%Ash.Resource.Aggregate{default: default}) when not is_nil(default), do: false
  defp nullable?(%{type: {:array, _type}}), do: true
  defp nullable?(field), do: Map.get(field, :allow_nil?, true)

  defp type_operators(%{type: t})
       when t in [Ash.Type.UUID, Ash.Type.UUIDv7, Ash.Type.Atom, Ash.Type.Boolean],
       do: @equality

  defp type_operators(%{type: t}) when t in [Ash.Type.String, Ash.Type.CiString],
    do: @equality ++ ~w(contains not_contains starts_with ends_with)

  defp type_operators(%{type: t})
       when t in [Ash.Type.Date, Ash.Type.Integer, Ash.Type.Decimal],
       do: @equality ++ @comparisons

  defp type_operators(%{type: t}) when t in @datetime_types, do: @comparisons ++ ["on"]

  defp type_operators(%{type: Ash.Type.Float}), do: @comparisons

  # A `Money` compares by amount. A map compares what it holds at a key path.
  defp type_operators(field) do
    cond do
      CustomFilter.money?(field) -> @equality ++ @comparisons
      MapFilter.map_type?(field.type) -> MapFilter.operators()
      true -> []
    end
  end

  defp notify(%{assigns: %{on_apply: on_apply}}, applied) when is_function(on_apply, 1),
    do: on_apply.(as_text(applied))

  defp notify(_socket, applied), do: notify_parent(applied)

  defp as_text(%CustomFilter{} = applied), do: CustomFilter.to_string!(applied)
  defp as_text(:none), do: nil

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})
end
