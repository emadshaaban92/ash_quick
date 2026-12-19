defmodule AshQuick.LiveView.Components.DetailsView do
  @moduledoc false
  use Phoenix.Component
  use Gettext, backend: AshQuick.Gettext
  import AshQuick.Components, only: [icon: 1, header: 1]
  alias AshQuick.Labels
  alias Phoenix.LiveView.JS

  import AshQuick.LiveView.Components.FieldValue

  alias AshQuick.LiveView.DetailsUtils
  alias AshQuick.LiveView.Utils
  alias AshQuick.LiveView.QuickField
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.Components.Menu

  def details_view(%{record: nil} = assigns) do
    ~H"""
    <AshQuick.Components.not_found />
    """
  end

  def details_view(assigns) do
    # One linker for the header's writers and the fields' records, so the access
    # control is asked once per render.
    assigns =
      assigns
      |> assign_new(:neighbours, fn -> nil end)
      |> assign(
        :linker,
        assigns.resource
        |> linkable_resources(assigns.fields)
        |> AshQuick.Nav.Info.details_linker(assigns.scope)
      )

    ~H"""
    <section id="details-menus" class="bg-base-200 p-3 sm:p-5">
      <AshQuick.Components.details_header
        record={@record}
        scope={@scope}
        base_path={@base_path}
        params={@params}
        neighbours={@neighbours}
        featured={@options.details_featured_actions}
        linker={@linker}
      />
      <AshQuick.Components.details_fields
        record={@record}
        scope={@scope}
        fields={@fields}
        linker={@linker}
      />
    </section>
    """
  end

  def render_not_found(assigns) do
    ~H"""
    <div class="min-h-screen flex flex-col items-center justify-center p-5 bg-base-200">
      <div class="text-center">
        <div class="mb-4">
          <.icon
            name="hero-exclamation-circle"
            class="h-24 w-24 text-error mx-auto"
          />
        </div>
        <h1 class="text-5xl font-bold text-base-content mb-4">404</h1>
        <p class="text-xl text-base-content/70 mb-8">
          {gettext("The resource you're looking for could not be found.")}
        </p>
        <.link navigate="/" class="btn btn-primary">
          <.icon name="hero-arrow-left" class="w-5 h-5 rtl:rotate-180" /> {gettext("Go back home")}
        </.link>
      </div>
    </div>
    """
  end

  def render_details_header(%{record: %resource{}} = assigns) do
    {featured, overflow} =
      assigns.record
      |> available_actions(assigns.scope)
      |> Enum.split_with(&(&1.name in assigns.featured))

    assigns =
      assigns
      |> assign(:featured_actions, featured)
      |> assign(:overflow_actions, overflow)
      |> assign(:back, back_path(assigns.base_path, assigns.params))
      |> update(:linker, fn
        nil ->
          resource |> linkable_resources([]) |> AshQuick.Nav.Info.details_linker(assigns.scope)

        linker ->
          linker
      end)

    ~H"""
    <div id={@id} class={@class} phx-hook={Menu.hook()}>
      <.header class="p-5 flex-wrap">
        <.link
          :if={@back}
          patch={@back}
          class="btn btn-ghost btn-sm btn-square"
          aria-label={gettext("Back to list")}
        >
          <.icon name="hero-arrow-left" class="w-5 h-5 rtl:rotate-180" />
        </.link>
        <%= if @title != [] do %>
          {render_slot(@title)}
        <% else %>
          <span dir={text_dir(title(@record))}>{title(@record)}</span>
        <% end %>
        <:subtitle>
          <%= if @subtitle != [] do %>
            {render_slot(@subtitle)}
          <% else %>
            <.bookkeeping_header record={@record} linker={@linker} scope={@scope} />
          <% end %>
        </:subtitle>
        <:actions>
          <div class="flex flex-wrap items-center justify-end gap-1">
            {render_slot(@actions)}
            <.action_button_markup :for={action <- @featured_actions} record={@record} action={action}>
              {Labels.name(action.name, @record.__struct__)}
            </.action_button_markup>
            <.overflow_actions_dropdown
              :if={@overflow_actions != []}
              id={"#{@id}-more-actions-dropdown"}
              record={@record}
              actions={@overflow_actions}
            />
            <AshQuick.Components.neighbour_nav neighbours={@neighbours} />
          </div>
        </:actions>
      </.header>
    </div>
    """
  end

  defp back_path(nil, _params), do: nil
  defp back_path(base_path, nil), do: base_path

  defp back_path(base_path, %URLParams{} = params),
    do: URLParams.full_path(base_path, URLParams.to_list_params(params))

  def render_details_fields(%{record: %resource{}} = assigns) do
    fields = Enum.map(assigns.fields, &quick_field(&1, resource))

    assigns =
      assigns
      |> assign(:fields, fields)
      |> update(:linker, fn
        nil -> fields_linker(resource, fields, assigns.scope)
        linker -> linker
      end)

    ~H"""
    <div class={["card bg-base-100 shadow-md p-5 mt-2", @class]}>
      <dl class="-my-4 divide-y divide-base-200">
        <div
          :for={{field, index} <- Enum.with_index(@fields)}
          data-field={QuickField.data_field(field)}
          class="flex gap-4 py-4 text-sm leading-6 sm:gap-8"
        >
          <dt class="w-1/4 flex-none text-base-content/60">
            {Labels.field(field)}
          </dt>
          <dd class="w-3/4 min-w-0 text-base-content">
            <.render_field
              field={field}
              id={"#{Ash.Resource.Info.short_name(@record.__struct__)}-field-#{index}"}
              record={@record}
              scope={@scope}
              linker={@linker}
            />
          </dd>
        </div>
      </dl>
    </div>
    """
  end

  def render_field_value(%{record: %resource{}} = assigns) do
    field = quick_field(assigns.field, resource)

    assigns =
      assigns
      |> assign(:field, field)
      |> update(:linker, fn
        nil -> fields_linker(resource, [field], assigns.scope)
        linker -> linker
      end)

    ~H"""
    <.render_field field={@field} id={@id} record={@record} scope={@scope} linker={@linker} />
    """
  end

  defp quick_field(%QuickField{} = field, _resource), do: field
  defp quick_field(spec, resource), do: QuickField.normalize(spec, resource)

  defp fields_linker(resource, fields, scope) do
    resource
    |> DetailsUtils.linked_records(fields)
    |> Enum.map(&elem(&1, 1))
    |> AshQuick.Nav.Info.details_linker(scope)
  end

  # "Created by X on Y" and "Last updated by Z on W", one line each, from what
  # the resource declared under `bookkeeping`.
  #
  # Each half can be missing on its own: a resource may record no last write or
  # no creator, and a reader may not be allowed to see the actor.
  #
  # The updated half is left out when it repeats the created one: both
  # timestamps are within `@same_write_tolerance` and both writers are loaded
  # and have the same primary key. Otherwise a record nobody edited would say
  # the same thing twice.
  #
  # The writer links to their details page when the reader may go there. The
  # link carries the display hint as a tooltip and in its accessible name.
  defp bookkeeping_header(%{record: %resource{} = record, linker: linker, scope: scope} = assigns) do
    timezone = AshQuick.Scope.timezone(scope)

    lines =
      [
        {:created, AshQuick.Info.inserted_at_field(resource),
         AshQuick.Info.inserted_by_field(resource)},
        {:updated, AshQuick.Info.updated_at_field(resource),
         AshQuick.Info.updated_by_field(resource)}
      ]
      |> Enum.map(fn {kind, at_field, by_field} ->
        at = at_field && Map.get(record, at_field)
        writer = by_field && Map.get(record, by_field)

        %{
          at: at,
          writer: writer,
          parts: half(kind, timestamp(at, timezone), actor(writer, linker.(writer)))
        }
      end)
      |> Enum.reject(&is_nil(&1.parts))
      |> drop_repeated_update()
      |> Enum.map(& &1.parts)

    assigns = assign(assigns, :lines, lines)

    # No whitespace between the tags, or it would show in the sentence.
    ~H"""
    <span :for={line <- @lines} class="block"><.bookkeeping_part :for={part <- line} part={part} /></span>
    """
  end

  # One second, in microseconds.
  @same_write_tolerance 1_000_000

  defp drop_repeated_update([created, updated]) do
    if same_moment?(created.at, updated.at) and same_writer?(created.writer, updated.writer),
      do: [created],
      else: [created, updated]
  end

  defp drop_repeated_update(lines), do: lines

  defp same_moment?(%DateTime{} = created, %DateTime{} = updated),
    do: abs(DateTime.diff(updated, created, :microsecond)) <= @same_write_tolerance

  defp same_moment?(_created, _updated), do: false

  # Only two loaded records can be compared.
  defp same_writer?(created, updated) do
    case {writer_key(created), writer_key(updated)} do
      {nil, _updated} -> false
      {created, updated} -> created == updated
    end
  end

  defp writer_key(%resource{} = writer) do
    if Ash.Resource.Info.resource?(resource) do
      {resource, Map.take(writer, Ash.Resource.Info.primary_key(resource))}
    end
  end

  defp writer_key(_writer), do: nil

  defp title(record), do: AshQuick.Info.display_value(record) || Map.get(record, :id)

  defp bookkeeping_part(%{part: text} = assigns) when is_binary(text), do: ~H"{@part}"

  # A writer's name gets its own text direction, as in `field_value/1`.
  defp bookkeeping_part(%{part: %{path: nil}} = assigns) do
    assigns = assign(assigns, :dir, text_dir(assigns.part.label))

    ~H"""
    <span dir={@dir}>{@part.label}</span>
    """
  end

  defp bookkeeping_part(assigns) do
    assigns = assign(assigns, :dir, text_dir(assigns.part.label))

    ~H"""
    <.hinted_link navigate={@part.path} label={@part.label} hint={@part.hint}><span dir={@dir}>{@part.label}</span></.hinted_link>
    """
  end

  # The writers' resource, when the header names any, and every resource a
  # details field names a record of.
  defp linkable_resources(resource, fields) do
    actors =
      case {AshQuick.Config.actor_resource(), AshQuick.Info.actor_fields(resource)} do
        {nil, _fields} -> []
        {_actor, []} -> []
        {actor, _fields} -> [actor]
      end

    related = resource |> DetailsUtils.linked_records(fields) |> Enum.map(&elem(&1, 1))

    actors ++ related
  end

  # The sentence is translated whole with a marker for the writer and then split
  # at the marker, so the writer can be markup wherever the translation puts it.
  @actor_marker "\u{E000}"

  defp half(kind, at, actor) do
    case sentence(kind, actor && @actor_marker, at) do
      nil -> nil
      text when is_nil(actor) -> [text]
      text -> text |> String.split(@actor_marker) |> Enum.intersperse(actor)
    end
  end

  # Every combination is a whole sentence, because word order differs between
  # languages.
  defp sentence(_kind, nil, nil), do: nil
  defp sentence(:created, nil, at), do: gettext("Created on %{at}", at: at)
  defp sentence(:created, actor, nil), do: gettext("Created by %{actor}", actor: actor)

  defp sentence(:created, actor, at),
    do: gettext("Created by %{actor} on %{at}", actor: actor, at: at)

  defp sentence(:updated, nil, at), do: gettext("Last updated on %{at}", at: at)
  defp sentence(:updated, actor, nil), do: gettext("Last updated by %{actor}", actor: actor)

  defp sentence(:updated, actor, at),
    do: gettext("Last updated by %{actor} on %{at}", actor: actor, at: at)

  defp timestamp(%DateTime{} = at, timezone), do: AshQuick.Config.format_datetime(at, timezone)
  defp timestamp(_at, _timezone), do: nil

  # `AshQuick.Info.display_value/1` handles `nil`, `Ash.NotLoaded` and
  # `Ash.ForbiddenField`, so a reader who cannot see the actor gets the sentence
  # without a name. It also masks a `sensitive?` label.
  defp actor(writer, path) do
    case AshQuick.Info.display_value(writer) do
      nil -> nil
      label -> %{label: label, hint: path && AshQuick.Info.display_hint_value(writer), path: path}
    end
  end

  defp render_field(%{field: %QuickField{widget: widget, path: path}, record: record} = assigns)
       when is_function(widget) do
    assigns = assigns |> assign(:value, QuickField.resolve_value(record, path))

    # A widget is never given an `Ash.ForbiddenField`. `field_value/1` renders
    # it.
    case assigns.value do
      %Ash.ForbiddenField{} -> ~H"<.field_value value={@value} path={[]} scope={@scope} />"
      _ -> widget.(assigns)
    end
  end

  # An attachment field gets its own image viewer, and a stored map its Raw JSON,
  # named from `id`. The default page names them by the field's position,
  # because a field can be listed twice, with the resource in the name so it
  # does not clash with a host's ids.
  defp render_field(%{field: %QuickField{path: path}, record: record} = assigns) do
    assigns =
      assigns
      |> assign(:value, record)
      |> assign(:path, path)
      |> assign(:viewer, assigns.id && "#{assigns.id}-viewer")

    ~H"""
    <.field_value
      value={@value}
      path={@path}
      scope={@scope}
      viewer={@viewer}
      viewer_label={Labels.field(@field)}
      linker={@linker}
      view={:details}
      dom_id={@id}
    />
    """
  end

  defp available_actions(%resource{} = record, scope) do
    resource
    |> Utils.record_actions()
    |> Utils.reject_redundant_activation(record)
    |> Stream.filter(&AshQuick.can?({record, &1}, scope, :ash_quick_details))
  end

  def render_action_button(%{record: %resource{} = record, action: name} = assigns) do
    action =
      resource
      |> Utils.record_actions()
      |> Utils.reject_redundant_activation(record)
      |> Enum.find(&(&1.name == name))

    assigns = assign(assigns, :action, action)

    ~H"""
    <.action_button_markup
      :if={@action && AshQuick.can?({@record, @action}, @scope, :ash_quick_details)}
      record={@record}
      action={@action}
      class={@class}
    >
      <%= if @inner_block != [] do %>
        {render_slot(@inner_block)}
      <% else %>
        {Labels.name(@action.name, @record.__struct__)}
      <% end %>
    </.action_button_markup>
    """
  end

  attr :record, :any, required: true
  attr :action, :any, required: true
  attr :class, :any, default: nil
  slot :inner_block, required: true

  defp action_button_markup(assigns) do
    ~H"""
    <button
      type="button"
      phx-click={JS.push("row_action_click", value: %{id: @record.id, action_name: @action.name})}
      class={[
        "btn btn-sm",
        if(@action.type == :destroy, do: "btn-error", else: "btn-primary"),
        @class
      ]}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  defp overflow_actions_dropdown(assigns) do
    ~H"""
    <Menu.menu
      id={@id}
      class="dropdown-end"
      trigger_class="btn btn-outline btn-sm btn-square"
      content_class="menu w-48 p-2"
      label={gettext("More actions")}
    >
      <:trigger><.icon name="hero-ellipsis-vertical" class="w-5 h-5" /></:trigger>
      <li :for={action <- @actions} role="none">
        <.overflow_action_item record={@record} action={action} />
      </li>
    </Menu.menu>
    """
  end

  defp overflow_action_item(assigns) do
    ~H"""
    <.link
      role="menuitem"
      tabindex="-1"
      phx-click={JS.push("row_action_click", value: %{id: @record.id, action_name: @action.name})}
    >
      {Labels.name(@action.name, @record.__struct__)}
    </.link>
    """
  end
end
