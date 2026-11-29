defmodule AshQuick.LiveView.Components.FieldValue do
  @moduledoc false
  use Phoenix.Component
  use Gettext, backend: AshQuick.Gettext

  alias AshQuick.Labels
  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.Components.MapValue
  alias AshQuick.LiveView.QuickField
  alias AshQuick.LiveView.StoredMap

  attr :value, :any, required: true
  attr :path, :any, required: true
  attr :ash_field, :any, default: nil

  attr :resource, :atom,
    default: nil,
    doc: "the resource `ash_field` belongs to, whose declared labels name its values"

  attr :scope, :any,
    default: nil,
    doc:
      "the page's request scope, which an attachment's state is read for, and whose zone a timestamp reads in"

  attr :viewer, :string,
    default: nil,
    doc:
      "an id for an attachment field's `AshQuick.Components.attachment_viewer/1`; none when nil"

  attr :viewer_label, :string,
    default: nil,
    doc: "that viewer's accessible name, as the page labels the field; the field's name when nil"

  attr :linker, :any,
    default: nil,
    doc:
      "a function from a record to its details path or `nil`, from `AshQuick.Nav.Info.details_linker/3`; a related record is plain text when nil"

  attr :view, :atom,
    default: :cell,
    values: [:cell, :details],
    doc:
      "where the value shows: a list cell, or a details page, which spells a stored map out in full"

  attr :dom_id, :string,
    default: nil,
    doc: "a prefix for ids of the value's own elements, such as a stored map's Copy button"

  def field_value(%{value: nil} = assigns) do
    ~H"""
    <span></span>
    """
  end

  # A field hidden by a field policy holds an `Ash.ForbiddenField`. It is drawn
  # as a mark, so a hidden value is not taken for an empty one. Matched before
  # every other clause.
  def field_value(%{value: %Ash.ForbiddenField{}} = assigns) do
    ~H"""
    <span class="text-base-content/50" title={gettext("Hidden")}>
      <span aria-hidden="true">—</span><span class="sr-only">{gettext("Hidden")}</span>
    </span>
    """
  end

  # A `sensitive?` field is masked whatever it holds, so it is matched before
  # any clause that formats the value.
  def field_value(%{path: [], ash_field: %{sensitive?: true}} = assigns) do
    ~H"""
    <span>{AshQuick.Info.mask(@value)}</span>
    """
  end

  def field_value(%{ash_field: %{type: AshQuick.AshTypes.Attachment}} = assigns) do
    assigns =
      assign(assigns, :states, AshQuick.Storage.states_for([assigns.value], scope: assigns.scope))

    ~H"""
    <AshQuick.Components.attachment_viewer
      :if={@viewer}
      id={@viewer}
      label={@viewer_label || Labels.name(@ash_field.name, @resource)}
      values={List.wrap(@value)}
      states={@states}
    />
    <.attachment_preview value={@value} states={@states} viewer={@viewer} />
    """
  end

  def field_value(%{ash_field: %{type: {:array, AshQuick.AshTypes.Attachment}}} = assigns) do
    assigns =
      assign(assigns, :states, AshQuick.Storage.states_for(assigns.value, scope: assigns.scope))

    ~H"""
    <AshQuick.Components.attachment_viewer
      :if={@viewer}
      id={@viewer}
      label={@viewer_label || Labels.name(@ash_field.name, @resource)}
      values={@value}
      states={@states}
    />
    <div class="flex flex-wrap gap-2">
      <.attachment_preview :for={value <- @value} value={value} states={@states} viewer={@viewer} />
    </div>
    """
  end

  # Whether the field has a fixed set of values cannot be asked in a guard, so
  # it is asked once here.
  def field_value(assigns) when not is_map_key(assigns, :choice) do
    assigns
    |> assign(:choice, EnumOptions.kind(assigns[:ash_field]))
    |> assign(:stored_map?, assigns.path == [] and StoredMap.field?(assigns[:ash_field]))
    |> field_value()
  end

  # A map whose shape is only known at runtime, or a list of them. See
  # `AshQuick.LiveView.StoredMap`.
  def field_value(%{stored_map?: true, value: value} = assigns)
      when is_non_struct_map(value) or is_list(value) do
    ~H"""
    <MapValue.details :if={@view == :details} value={@value} id={@dom_id} />
    <MapValue.cell :if={@view != :details} value={@value} />
    """
  end

  # A value of a field with a fixed set is shown as its label.
  def field_value(%{choice: choice, value: value} = assigns)
      when choice != nil and (is_atom(value) or is_binary(value)) do
    ~H"""
    <span>{EnumOptions.label(@ash_field, @value, @resource)}</span>
    """
  end

  # Each item is shown as its own badge, with no character between them: a comma
  # or a dash could be read as part of a value (`-5`, `1,000`).
  def field_value(%{value: value} = assigns) when is_list(value) do
    ~H"""
    <.badges items={@value}>
      <:item :let={item}>
        <.field_value
          value={item}
          path={@path}
          ash_field={@ash_field}
          resource={@resource}
          scope={@scope}
          linker={@linker}
        />
      </:item>
    </.badges>
    """
  end

  # Shown as Yes or No. Exports keep `true`/`false`.
  def field_value(%{value: value} = assigns) when is_boolean(value) do
    ~H"""
    <span>{if @value, do: gettext("Yes"), else: gettext("No")}</span>
    """
  end

  def field_value(%{value: value} = assigns) when is_atom(value) do
    ~H"""
    <span>{EnumOptions.label(@ash_field, @value, @resource)}</span>
    """
  end

  def field_value(%{path: [path]} = assigns) do
    assigns = assigns |> assign(path: path)

    ~H"""
    <.field_value
      value={@value}
      path={@path}
      scope={@scope}
      viewer={@viewer}
      viewer_label={@viewer_label}
      linker={@linker}
      view={@view}
      dom_id={@dom_id}
    />
    """
  end

  def field_value(%{path: field_name} = assigns) when is_atom(field_name) do
    assigns =
      assigns
      |> assign(ash_field: Ash.Resource.Info.field(assigns.value, field_name))
      |> assign(resource: Map.get(assigns.value, :__struct__))
      |> assign(value: Map.get(assigns.value, field_name))
      |> assign(path: [])

    ~H"""
    <.field_value
      value={@value}
      path={@path}
      ash_field={@ash_field}
      resource={@resource}
      scope={@scope}
      viewer={@viewer}
      viewer_label={@viewer_label}
      linker={@linker}
      view={@view}
      dom_id={@dom_id}
    />
    """
  end

  def field_value(%{path: {relationship_name, rest}} = assigns)
      when is_atom(relationship_name) do
    relationship = Ash.Resource.Info.field(assigns.value, relationship_name)

    assigns =
      assigns
      |> assign(ash_field: relationship)
      |> assign(resource: Map.get(assigns.value, :__struct__))
      |> assign(value: Map.get(assigns.value, relationship_name))
      |> assign(path: rest)
      |> assign(:links_label?, assigns.linker != nil and label_path?(relationship, rest))

    ~H"""
    <%= case {@links_label?, @value} do %>
      <% {true, [_ | _]} -> %>
        <.badges items={@value}>
          <:item :let={item}>
            <.linked_label record={item} path={@path} scope={@scope} linker={@linker} />
          </:item>
        </.badges>
      <% {true, %_{}} -> %>
        <.linked_label record={@value} path={@path} scope={@scope} linker={@linker} />
      <% _ -> %>
        <.field_value
          value={@value}
          path={@path}
          ash_field={@ash_field}
          resource={@resource}
          scope={@scope}
          viewer={@viewer}
          viewer_label={@viewer_label}
          linker={@linker}
          view={@view}
          dom_id={@dom_id}
        />
    <% end %>
    """
  end

  # Dates and times are formatted by `AshQuick.Config`, a timestamp in the
  # reader's zone. `Phoenix.HTML.Safe` would print ISO 8601.
  def field_value(%{value: %DateTime{}} = assigns) do
    ~H"""
    <span>{AshQuick.Config.format_datetime(@value, AshQuick.Scope.timezone(@scope))}</span>
    """
  end

  def field_value(%{value: %NaiveDateTime{}} = assigns) do
    ~H"""
    <span>{AshQuick.Config.format_datetime(@value)}</span>
    """
  end

  def field_value(%{value: %Date{}} = assigns) do
    ~H"""
    <span>{AshQuick.Config.format_date(@value)}</span>
    """
  end

  def field_value(%{value: %Time{}} = assigns) do
    ~H"""
    <span>{AshQuick.Config.format_time(@value, format: :medium)}</span>
    """
  end

  # In the reader's locale. `Phoenix.HTML.Safe` would use Localize's own process
  # locale, which nothing sets.
  def field_value(%{value: %{__struct__: Money}} = assigns) do
    ~H"""
    <span>{AshQuick.Config.format_money(@value)}</span>
    """
  end

  # A number reads left to right on a right-to-left page too. Otherwise the
  # minus of `-12345` would show after the digits. It is grouped and written in
  # the reader's locale.
  def field_value(%{path: [], value: value} = assigns)
      when is_number(value) or is_struct(value, Decimal) do
    ~H"""
    <span dir="ltr">{AshQuick.Config.format_number(@value)}</span>
    """
  end

  # The text runs in the direction of its first letter, while the paragraph
  # stays aligned with the page.
  def field_value(%{path: [], ash_field: %{type: AshQuick.AshTypes.Text}} = assigns) do
    ~H"""
    <p class="w-11/12 pe-4 overflow-x-auto text-wrap"><span dir={text_dir(@value)}>{@value}</span></p>
    """
  end

  def field_value(%{path: [], value: %struct{}} = assigns) do
    assigns =
      assigns
      |> assign(:record_label, record_label(struct, assigns.value))
      |> assign(:record_path, record_path(struct, assigns.value, assigns.linker))

    ~H"""
    <.maybe_hinted_link
      navigate={@record_path}
      label={@record_label}
      hint={AshQuick.Info.display_hint_value(@value)}
    ><span dir={text_dir(@record_label || @value)}>{@record_label || @value}</span></.maybe_hinted_link>
    """
  end

  # Typed text is shown in its own direction. See `text_dir/1`.
  def field_value(%{path: []} = assigns) do
    ~H"""
    <span dir={text_dir(@value)}>{@value}</span>
    """
  end

  # A list's items as badges, read by a screen reader as a list. An empty list
  # renders nothing. The space around each badge keeps copied text apart: `red
  # green`, not `redgreen`.
  attr :items, :list, required: true
  slot :item, required: true

  defp badges(assigns) do
    ~H"""
    <span :if={@items != []} role="list" class="inline-flex flex-wrap gap-1 align-middle">
      <span
        :for={item <- @items}
        role="listitem"
        class="badge badge-ghost badge-sm h-auto min-h-5 py-0.5 max-w-full whitespace-normal"
      >
        {render_slot(@item, item)}
      </span>
    </span>
    """
  end

  @doc false
  # The direction of typed text: that of its first letter, as `dir="auto"` finds
  # it, or left to right when it has no letter.
  #
  # On a right-to-left page a phone number such as `+20 100 123 4567` would read
  # `20 100 123 4567+`. `dir="auto"` does not help for digits and signs, because
  # they are not letters. Such values read left to right in Arabic and Hebrew
  # too.
  #
  # `nil` (no `dir`) for anything that is not text. Bytes that are not UTF-8 are
  # left to the browser.
  def text_dir(text) when is_binary(text) do
    cond do
      not String.valid?(text) -> "auto"
      Regex.match?(~r/\p{L}/u, text) -> "auto"
      true -> "ltr"
    end
  end

  # An id shown when a record has no label.
  def text_dir(number) when is_number(number), do: "ltr"

  # A struct that implements `String.Chars`, such as an `Ash.CiString`.
  def text_dir(value) when is_struct(value) do
    if String.Chars.impl_for(value), do: value |> to_string() |> text_dir()
  end

  def text_dir(_value), do: nil

  @doc false
  # A link to a record's details page with its display hint as a tooltip and in
  # its accessible name.
  attr :navigate, :string, required: true
  attr :label, :string, required: true, doc: "what the link's accessible name starts with"
  attr :hint, :string, default: nil
  slot :inner_block, required: true

  def hinted_link(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class="link"
      title={@hint}
      aria-label={@hint && label_with_hint(@label, @hint)}
    >{render_slot(@inner_block)}</.link>
    """
  end

  # `hinted_link/1` when there is a page to link to, else the content alone.
  attr :navigate, :string, default: nil
  attr :label, :string, default: nil
  attr :hint, :string, default: nil
  slot :inner_block, required: true

  defp maybe_hinted_link(%{navigate: nil} = assigns), do: ~H"{render_slot(@inner_block)}"

  defp maybe_hinted_link(assigns) do
    ~H"""
    <.hinted_link navigate={@navigate} label={@label} hint={@hint}>{render_slot(@inner_block)}</.hinted_link>
    """
  end

  @doc false
  # A label with its hint, worded by the locale.
  def label_with_hint(label, nil), do: label
  def label_with_hint(label, hint), do: gettext("%{label} (%{hint})", label: label, hint: hint)

  # A related record named by its label field. The label is rendered through its
  # own field, and is a link only when it can be read.
  attr :record, :any, required: true
  attr :path, :any, required: true
  attr :scope, :any, default: nil
  attr :linker, :any, required: true

  defp linked_label(assigns) do
    label = AshQuick.Info.display_value(assigns.record)

    assigns =
      assigns
      |> assign(:label, label)
      |> assign(:navigate, label && assigns.linker.(assigns.record))

    ~H"""
    <.maybe_hinted_link
      navigate={@navigate}
      label={@label}
      hint={AshQuick.Info.display_hint_value(@record)}
    ><.field_value value={@record} path={@path} scope={@scope} /></.maybe_hinted_link>
    """
  end

  # Only for a label that can be read. The id `record_label/2` falls back to is
  # not linked.
  defp record_path(_struct, _value, nil), do: nil

  defp record_path(struct, value, linker) do
    if labelled_resource?(struct) and AshQuick.Info.display_value(value) != nil,
      do: linker.(value)
  end

  # A path from a relationship to the destination's display label names the
  # record too: `{[brand: :name], label: "Maker"}` links the brand.
  defp label_path?(%{destination: destination}, rest) when rest not in [nil, []],
    do: QuickField.names_record?(destination, rest)

  defp label_path?(_relationship, _rest), do: false

  defp labelled_resource?(struct) do
    Ash.Resource.Info.resource?(struct) and not Ash.Resource.Info.embedded?(struct) and
      AshQuick in Spark.extensions(struct)
  end

  # A field path that stops at a relationship is a whole record, shown by its
  # resource's display label. `nil` for anything else (a Money, an embed, an
  # unloaded relationship), which renders itself.
  #
  # A record cannot render itself, so one without a loaded label or an `:id`
  # gives `""`.
  defp record_label(struct, value) do
    if Ash.Resource.Info.resource?(struct) and not Ash.Resource.Info.embedded?(struct) do
      AshQuick.Info.display_value(value) || Map.get(value, :id) || ""
    end
  end

  attr :value, :any, required: true
  attr :states, :map, default: %{}

  attr :viewer, :string,
    default: nil,
    doc: "the id of an `AshQuick.Components.attachment_viewer/1` a servable image opens"

  def attachment_preview(%{value: nil} = assigns) do
    ~H"""
    <span></span>
    """
  end

  # A servable video gets a player. Everything else falls through to
  # `attachment_img/1`.
  def attachment_preview(
        %{value: %AshQuick.AshTypes.Attachment.Value{file_type: :video}} = assigns
      ) do
    assigns =
      assign(
        assigns,
        :resolution,
        AshQuick.Storage.url_for(assigns.value, states: assigns.states)
      )

    ~H"""
    <video :if={match?({:ok, _}, @resolution)} class="max-w-36" controls preload="metadata">
      <source src={elem(@resolution, 1)} />
    </video>
    <AshQuick.Components.attachment_img
      :if={not match?({:ok, _}, @resolution)}
      value={@value}
      states={@states}
      class="max-w-36 px-3 py-2"
    />
    """
  end

  # A servable document is a link, opened in a new tab. The object's headers
  # decide whether the browser shows or downloads it.
  def attachment_preview(
        %{value: %AshQuick.AshTypes.Attachment.Value{file_type: :document}} = assigns
      ) do
    assigns =
      assign(
        assigns,
        :resolution,
        AshQuick.Storage.url_for(assigns.value, states: assigns.states)
      )

    ~H"""
    <a
      :if={match?({:ok, _}, @resolution)}
      href={elem(@resolution, 1)}
      target="_blank"
      rel="noopener noreferrer"
      class="link inline-flex items-center gap-1 text-sm"
    >
      <AshQuick.Components.icon name="hero-document" class="w-4 h-4" />
      {AshQuick.AshTypes.Attachment.Value.display_name(@value)}
    </a>
    <AshQuick.Components.attachment_img
      :if={not match?({:ok, _}, @resolution)}
      value={@value}
      states={@states}
      class="max-w-36 px-3 py-2"
    />
    """
  end

  # Only a servable image opens the viewer. The thumbnail uses the URL resolved
  # here.
  def attachment_preview(
        %{value: %AshQuick.AshTypes.Attachment.Value{file_type: :image}, viewer: viewer} =
          assigns
      )
      when is_binary(viewer) do
    assigns =
      assign(
        assigns,
        :resolution,
        AshQuick.Storage.url_for(assigns.value, states: assigns.states)
      )

    ~H"""
    <button
      :if={match?({:ok, _}, @resolution)}
      type="button"
      data-attachment-viewer={@viewer}
      data-attachment-view={@value.key}
      class="cursor-zoom-in transition hover:opacity-80"
      aria-label={
        gettext("View %{name}", name: AshQuick.AshTypes.Attachment.Value.display_name(@value))
      }
    >
      <img src={elem(@resolution, 1)} alt="" class="max-w-36" />
    </button>
    <AshQuick.Components.attachment_img
      :if={not match?({:ok, _}, @resolution)}
      value={@value}
      states={@states}
      class="max-w-36"
    />
    """
  end

  def attachment_preview(%{value: %AshQuick.AshTypes.Attachment.Value{}} = assigns) do
    ~H"""
    <AshQuick.Components.attachment_img value={@value} states={@states} class="max-w-36" />
    """
  end
end
