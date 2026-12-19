defmodule AshQuick.Components do
  @moduledoc """
  The UI components AshQuick pages are built from.

  They are AshQuick's own copies of the standard Phoenix CoreComponents, and
  a few more. They are styled with daisyUI classes.

  ## Components

    * `icon/1` — a Heroicon
    * `nav_icon/1` — the icon of an `AshQuick.Nav` entry or group
    * `attachment_img/1` — an attachment's image, or a placeholder while the
      host is still holding the object
    * `attachment_preview/1` — a small preview of one attachment: a
      thumbnail, a player or a link
    * `attachment_viewer/1` — images at full size, in a dialog that steps
      through them
    * `attachment_row/1` — one stored attachment: a preview, its name and a ✕
    * `attachment_dropzone/1` — a drop zone over an upload, with the files
      being uploaded
    * `label/1` — a form label
    * `error/1` — an error message
    * `button/1` — a button
    * `header/1` — a page header with a title and actions
    * `neighbour_nav/1` — a details page's previous and next arrows, with
      the record's position in its list
    * `details_header/1` — a details page's header: back link, title,
      action buttons and arrows
    * `action_button/1` — a button that opens one of the record's actions,
      drawn only when the actor may run it
    * `details_fields/1` — a details page's rows of fields
    * `field_value/1` — one field's value, as a details page draws it
    * `not_found/1` — the page for a record that is not there
    * `form_fields/1` — some or all of an action form's fields, as the
      built-in form draws them
    * `cancel_button/1` — the built-in form's Cancel, back to the page
      under the modal
    * `simple_form/1` — a form with a submit button
    * `input/1` — a form input (text, checkbox, select, textarea and more)
    * `zoned_datetime_input/1` — a timestamp input beside the zone it is
      typed in

  `translate_error/1` turns an error tuple into text.

  ## Using them in a QuickView

  `use AshQuick.LiveView.QuickView` imports nothing from this module. A
  custom template or widget calls a component with its module name:

      <AshQuick.Components.icon name="hero-check" />

  To write `<.icon>`, import what you use in the QuickView module:

      import AshQuick.Components, only: [icon: 1, button: 1]

  An imported function clashes with a function of the same name and arity
  that the module defines or imports from elsewhere, once it is called
  without a module name. So import by name with `only:`.
  """
  use Phoenix.Component
  use Gettext, backend: AshQuick.Gettext

  alias AshQuick.LiveView.Components.DetailsView
  alias AshQuick.LiveView.Components.FormView
  alias AshQuick.LiveView.Components.FieldHelp

  ## Icons

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  ## Examples

      <.icon name="hero-x-mark-solid" />
      <.icon name="hero-arrow-path" class="ms-1 w-3 h-3 animate-spin" />
  """
  attr :name, :string, required: true
  attr :class, :string, default: nil

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  @doc """
  Renders an icon declared on an `AshQuick.Nav` entry or group.

  A string is a Heroicon class. `{module, function}` and a one-argument
  function are function components. They are called with the `:class` given
  here, and can draw anything. With no icon, nothing is rendered.

  The caller sets the class, not the nav entry. So one icon can be drawn at
  different sizes in a sidebar, a grid tile and a menu.
  """
  attr :icon, :any, default: nil
  attr :class, :string, default: nil

  def nav_icon(%{icon: nil} = assigns) do
    ~H""
  end

  def nav_icon(%{icon: name} = assigns) when is_binary(name) do
    ~H"""
    <.icon name={@icon} class={@class} />
    """
  end

  def nav_icon(%{icon: icon, class: class}) when is_function(icon, 1) do
    icon.(%{class: class})
  end

  def nav_icon(%{icon: {module, function}, class: class}) do
    apply(module, function, [%{class: class}])
  end

  ## Attachments

  @doc """
  Renders an attachment as an `<img>`, or as a placeholder when the host is
  not serving the object yet.

  While the host holds an object, there are no bytes at its serving key, so
  an `<img>` pointed at it would show as broken. `AshQuick.Storage.url_for/2`
  tells the two cases apart. The placeholder takes the same `class`, so the
  layout around it does not move.

  Where a page renders more than one attachment, pass `states`: the result
  of one `AshQuick.Storage.states_for/2` call for the whole page, made with
  the page's `scope:`. The scope lets the host read the states as the person
  viewing the page. See `c:AshQuick.Storage.object_states/2`.

  ## The processing placeholder names its object

  A file a host holds is not served between the moment it is picked and the
  moment the form is saved. In that time this renders "Processing", and
  waiting does not change it. Only the browser that read the file has it.

  So the placeholder carries `data-attachment-key`, and a host can use it to
  show that browser its own local copy. Nothing in AshQuick reads the
  attribute.

  The placeholder also carries `data-attachment-placeholder-class`. It lists
  the classes that make it look like a placeholder. A host that puts an
  image in its place removes these classes, and so does not need its own
  copy of the list.

  ## Examples

      <.attachment_img value={img.attachment} alt={img.alt} class="w-16 h-16" />
      <.attachment_img :for={i <- @images} value={i.attachment} states={@states} />

  where `@states` was assigned once for the page:

      assign(socket, :states, AshQuick.Storage.states_for(attachments, scope: socket.assigns.scope))
  """
  attr :value, :any, required: true, doc: "an `AshQuick.AshTypes.Attachment.Value` or nil"

  attr :states, :map,
    default: %{},
    doc: "prefetched states from `AshQuick.Storage.states_for/2`, called with the page's `scope:`"

  attr :class, :any, default: nil
  attr :alt, :any, default: ""
  attr :rest, :global

  def attachment_img(%{value: nil} = assigns) do
    ~H"""
    <span></span>
    """
  end

  def attachment_img(assigns) do
    assigns =
      assign(
        assigns,
        :resolution,
        AshQuick.Storage.url_for(assigns.value, states: assigns.states)
      )

    ~H"""
    <img
      :if={match?({:ok, _}, @resolution)}
      src={elem(@resolution, 1)}
      alt={@alt}
      class={@class}
      {@rest}
    />
    <span
      :if={@resolution == :processing}
      data-attachment-key={@value.key}
      data-attachment-placeholder-class={processing_placeholder_class()}
      class={[@class, "inline-flex items-center justify-center", processing_placeholder_class()]}
      title={gettext("This file is still being processed")}
    >
      {gettext("Processing")}
    </span>
    <span
      :if={@resolution == :rejected}
      class={[@class, "inline-flex items-center justify-center bg-error/10 text-error text-xs"]}
      title={gettext("This file was refused")}
    >
      {gettext("Rejected")}
    </span>
    """
  end

  defp processing_placeholder_class, do: "bg-base-200 text-base-content/50 text-xs"

  @doc """
  Renders a small preview of one stored attachment, as AshQuick's own pages
  draw it.

  A servable image is a thumbnail, a video is a player, and a document is a
  link that opens in a new tab. An object the host is still holding or has
  refused is its placeholder, from `attachment_img/1`. A `nil` value renders
  an empty `<span>`.

  Give `viewer` the `id` of an `attachment_viewer/1` and a servable image
  becomes a button that opens that viewer at this image.

  ## Examples

      <.attachment_preview value={@product.photo} states={@states} />
  """
  attr :value, :any, required: true, doc: "an `AshQuick.AshTypes.Attachment.Value`, or nil"

  attr :states, :map,
    default: %{},
    doc: "prefetched states from `AshQuick.Storage.states_for/2`, called with the page's `scope:`"

  attr :viewer, :string,
    default: nil,
    doc: "the id of an `attachment_viewer/1` that a servable image opens"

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
    <.attachment_img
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
    <.attachment_img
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
    <.attachment_img
      :if={not match?({:ok, _}, @resolution)}
      value={@value}
      states={@states}
      class="max-w-36"
    />
    """
  end

  def attachment_preview(%{value: %AshQuick.AshTypes.Attachment.Value{}} = assigns) do
    ~H"""
    <.attachment_img value={@value} states={@states} class="max-w-36" />
    """
  end

  @doc """
  Renders the images of a list of attachments at full size, in a dialog
  that steps through them.

  A preview elsewhere on the page opens the dialog at its own image. Any
  element can do this: give it `data-attachment-viewer` with this viewer's
  `id`, and `data-attachment-view` with the attachment's key. Pass the same
  `id` as `viewer` to `attachment_preview/1`, and its image is rendered as
  such a button. These elements can be anywhere on the
  page, so a host keeps its own layout around them.

  Only an image that can be served gets a slide. An image the host is still
  holding or has refused, a video and a document get none, and their
  previews open nothing. With no image to show, the dialog is not rendered.

  Previous and next wrap around. So do the arrow keys, which follow the
  page's reading direction. A slide can also be swiped. Each slide has a
  link that opens its image in a new tab, at its original size. The dialog
  is opened in the browser, so a re-render keeps it open on the same image,
  even if that slide moved. It closes without a form, so it can be placed
  inside a form of the host.

  A slide's image is fetched when the slide is first shown, from the URL
  signed when the page rendered. On a page left open after the signature
  ends, a slide not yet seen does not load until the page renders again.
  The same is true of its Open link and every other signed link on the
  page.

  ## Examples

      <.attachment_viewer id="scans-viewer" values={@scans} states={@states} />

      <.attachment_preview
        :for={scan <- @scans}
        value={scan}
        states={@states}
        viewer="scans-viewer"
      />

  The `caption` slot gets each attachment. Use it to show more than the
  file name:

      <.attachment_viewer id="scans-viewer" values={@scans} states={@states}>
        <:caption :let={scan}>{scan.original_filename}, uploaded by {uploader(scan)}</:caption>
      </.attachment_viewer>
  """
  attr :id, :string, required: true
  attr :values, :list, required: true, doc: "`AshQuick.AshTypes.Attachment.Value`s, in order"
  attr :label, :string, default: nil, doc: "the dialog's accessible name; \"Images\" when nil"

  attr :states, :map,
    default: %{},
    doc: "prefetched states from `AshQuick.Storage.states_for/2`, called with the page's `scope:`"

  slot :caption, doc: "what a slide says under its image; given the attachment"

  def attachment_viewer(assigns) do
    assigns = assign(assigns, :slides, viewable_images(assigns.values, assigns.states))

    ~H"""
    <dialog
      :if={@slides != []}
      id={@id}
      class="modal"
      aria-label={@label || gettext("Images")}
      phx-hook=".AttachmentViewer"
      phx-mounted={Phoenix.LiveView.JS.ignore_attributes(["open"])}
    >
      <div class="modal-box relative w-11/12 max-w-6xl overflow-hidden p-0">
        <div class="relative">
          <div data-slides class="carousel w-full bg-base-300">
            <figure
              :for={{{value, url}, index} <- Enum.with_index(@slides)}
              data-attachment-slide={value.key}
              class="carousel-item w-full flex-col items-center"
            >
              <%!-- Lazy, so a viewer nobody opens fetches nothing; the box
              caps the image at what is left of the screen beside the caption. --%>
              <img
                src={url}
                alt={value.original_filename || ""}
                loading="lazy"
                class="h-[75vh] max-h-[calc(100dvh-5em-3.5rem)] w-full object-contain"
              />
              <figcaption class="flex h-14 w-full items-center gap-3 bg-base-100 px-4 text-sm">
                <span class="text-base-content/60">{index + 1} / {length(@slides)}</span>
                <span class="min-w-0 flex-1 truncate">
                  <%= if @caption != [] do %>
                    {render_slot(@caption, value)}
                  <% else %>
                    {AshQuick.AshTypes.Attachment.Value.display_name(value)}
                  <% end %>
                </span>
                <a href={url} target="_blank" rel="noopener noreferrer" class="btn btn-ghost btn-sm">
                  <.icon name="hero-arrow-top-right-on-square" class="w-4 h-4" /> {gettext("Open")}
                </a>
              </figcaption>
            </figure>
          </div>
          <button
            :if={length(@slides) > 1}
            type="button"
            data-step="-1"
            class="btn btn-circle absolute start-3 top-[calc(50%-1.75rem)] -translate-y-1/2"
            aria-label={gettext("Previous")}
          >
            <.icon name="hero-chevron-left" class="w-5 h-5 rtl:rotate-180" />
          </button>
          <button
            :if={length(@slides) > 1}
            type="button"
            data-step="1"
            class="btn btn-circle absolute end-3 top-[calc(50%-1.75rem)] -translate-y-1/2"
            aria-label={gettext("Next")}
          >
            <.icon name="hero-chevron-right" class="w-5 h-5 rtl:rotate-180" />
          </button>
        </div>
        <%!-- Closed by the hook rather than a `method="dialog"` form, which
        inside a host's form would be dropped, leaving these to submit it. --%>
        <button
          type="button"
          data-close
          class="btn btn-circle btn-sm absolute end-3 top-3"
          aria-label={gettext("Close")}
        >
          <.icon name="hero-x-mark" class="w-5 h-5" />
        </button>
      </div>
      <button type="button" data-close class="modal-backdrop">{gettext("Close")}</button>
    </dialog>
    <%!-- Bundled into the host's app.js rather than inline, so a strict CSP
    lets it run. --%>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".AttachmentViewer">
      export default {
        mounted() {
          // The slide shown, or being scrolled to: read off the scroll
          // position mid-animation, a second step would land short.
          this.index = 0
          this.onClick = e => {
            const trigger = e.target.closest?.("[data-attachment-viewer]")
            if (trigger?.dataset.attachmentViewer === this.el.id) return this.open(trigger.dataset.attachmentView)
            if (!this.el.contains(e.target)) return
            const step = e.target.closest("[data-step]")
            if (step) this.go(this.index + Number(step.dataset.step))
            else if (e.target.closest("[data-close]")) this.el.close()
          }
          // Focus is inside the scrolling carousel, which the arrow keys
          // would scroll too, against the step. A modified arrow is the
          // browser's or the field's (Alt+← goes back), so it is left alone.
          this.onKeydown = e => {
            if (!this.el.open || e.altKey || e.ctrlKey || e.metaKey || e.shiftKey) return
            if (e.target.isContentEditable || e.target.closest?.("input, textarea, select")) return
            const step = {ArrowLeft: -this.forward(), ArrowRight: this.forward()}[e.key]
            if (!step) return
            e.preventDefault()
            this.go(this.index + step)
          }
          // A swipe moves the carousel without a step; where it settles is
          // the slide shown.
          this.onScroll = e => {
            if (!e.target.matches?.("[data-slides]")) return
            clearTimeout(this.settling)
            this.settling = setTimeout(() => {
              const slides = this.slides()
              this.index = Math.round(Math.abs(slides.scrollLeft) / slides.clientWidth)
              this.key = slides.children[this.index]?.dataset.attachmentSlide
            }, 150)
          }
          document.addEventListener("click", this.onClick)
          window.addEventListener("keydown", this.onKeydown)
          this.el.addEventListener("scroll", this.onScroll, true)
        },
        // A re-render can add, drop or reorder slides under the open viewer:
        // it stays on the image it showed, or near where it was if that went.
        updated() {
          if (!this.el.open) return
          const items = [...this.slides().children]
          if (items[this.index]?.dataset.attachmentSlide === this.key) return
          const at = items.findIndex(item => item.dataset.attachmentSlide === this.key)
          this.go(at < 0 ? Math.min(this.index, items.length - 1) : at, "instant")
        },
        destroyed() {
          clearTimeout(this.settling)
          document.removeEventListener("click", this.onClick)
          window.removeEventListener("keydown", this.onKeydown)
        },
        slides() { return this.el.querySelector("[data-slides]") },
        forward() { return getComputedStyle(this.el).direction === "rtl" ? -1 : 1 },
        open(key) {
          const items = [...this.slides().children]
          const index = items.findIndex(item => item.dataset.attachmentSlide === key)
          if (index < 0) return
          this.el.showModal()
          this.go(index, "instant")
        },
        // Focus follows the slide, so Enter opens the image shown, not the
        // first one `showModal` focused.
        go(index, behavior = "smooth") {
          const items = this.slides().children
          this.index = (index + items.length) % items.length
          const item = items[this.index]
          this.key = item.dataset.attachmentSlide
          item.scrollIntoView({behavior, block: "nearest", inline: "start"})
          item.querySelector("a")?.focus({preventScroll: true})
        }
      }
    </script>
    """
  end

  defp viewable_images(values, states) do
    for %AshQuick.AshTypes.Attachment.Value{file_type: :image} = value <- values,
        {:ok, url} <- [AshQuick.Storage.url_for(value, states: states)],
        do: {value, url}
  end

  @doc """
  Renders one stored attachment as a row: a preview, its file name, and a ✕.

  The preview is `attachment_preview/1`: an image is a thumbnail, a video is
  a player, a document is a link, and an object the host is still holding is
  its placeholder. The ✕ is rendered only when `on_remove` is
  given, and runs that command. The default form widget pushes
  `"remove-attachment"` with the field and the row's position, and an
  AshQuick form then removes that position from its list.

  A host that wants more on each row (alt text, a featured flag,
  reordering) writes its own row, and can still use `attachment_dropzone/1`
  beside it.

  Render rows inside a `<ul>`.

  ## Examples

      <ul>
        <.attachment_row
          :for={{value, index} <- Enum.with_index(@values)}
          value={value}
          states={@states}
          on_remove={JS.push("remove-attachment", value: %{field: :documents, index: index})}
        />
      </ul>
  """
  attr :value, :any, required: true, doc: "an `AshQuick.AshTypes.Attachment.Value`"

  attr :states, :map,
    default: %{},
    doc: "prefetched states from `AshQuick.Storage.states_for/2`, called with the page's `scope:`"

  attr :on_remove, :any,
    default: nil,
    doc: "a `Phoenix.LiveView.JS` command (or event name) for the ✕; no ✕ when nil"

  attr :rest, :global

  def attachment_row(assigns) do
    ~H"""
    <li data-attachment-row class="flex items-center gap-3 py-2" {@rest}>
      <div class="w-20 shrink-0 overflow-hidden rounded-box">
        <.attachment_preview value={@value} states={@states} />
      </div>
      <span data-attachment-name class="grow truncate text-sm">
        {AshQuick.AshTypes.Attachment.Value.display_name(@value)}
      </span>
      <button
        :if={@on_remove}
        type="button"
        phx-click={@on_remove}
        aria-label={gettext("Remove")}
        class="btn btn-ghost btn-sm btn-square"
      >
        <.icon name="hero-x-mark" class="w-4 h-4" />
      </button>
    </li>
    """
  end

  @doc """
  Renders a drop zone over an upload, and the files being uploaded through
  it.

  The zone is a `<label>` around a visually hidden `live_file_input/1`. A
  click, a tap or the keyboard reaches the label. The label's `for` is the
  upload's ref, because `live_file_input/1` always uses the ref as the
  input's id. A label whose `for` names another id opens nothing. So the
  zone takes no `id`.

  Put `phx-drop-target` on the element that should take a drop. This is
  usually the whole card:

      <section phx-drop-target={@uploads.documents.ref}>
        <ul>...</ul>
        <.attachment_dropzone upload={@uploads.documents} prompt="Add more documents" />
      </section>

  Under the prompt, the zone shows the upload's limits: how many files at
  once, how large, and which extensions. Below that it lists each file
  being uploaded: an icon for its kind, its name, its progress, its errors,
  and a ✕. The ✕ pushes `cancel_event` with `entry` (the upload's name) and
  `ref`. An AshQuick form handles `"cancel-upload"` itself.
  """
  attr :upload, Phoenix.LiveView.UploadConfig, required: true
  attr :prompt, :string, required: true, doc: "what the zone offers, e.g. \"Add more documents\""
  attr :cancel_event, :string, default: "cancel-upload"

  def attachment_dropzone(assigns) do
    ~H"""
    <div data-attachment-dropzone class="phx-submit-loading:pointer-events-none">
      <label
        for={@upload.ref}
        class="flex flex-col items-center gap-1 p-5 text-center border-2 border-dashed border-base-300 rounded-box cursor-pointer hover:border-primary focus-within:border-primary"
      >
        <.icon name="hero-arrow-up-tray" class="w-6 h-6 text-base-content/50" />
        <span class="text-sm">
          {@prompt} — {gettext("drop them here or")}
          <span class="link link-primary">{gettext("browse")}</span>
        </span>
        <span class="text-xs text-base-content/60">{upload_limits(@upload)}</span>
        <.live_file_input upload={@upload} class="sr-only" />
      </label>

      <div :for={entry <- @upload.entries} data-upload-entry class="mt-2">
        <div class="flex items-center gap-2 text-sm text-base-content/70">
          <.icon name={entry_icon(entry.client_type)} class="w-4 h-4 shrink-0" />
          <span class="truncate">{entry.client_name}</span>
          <progress class="progress progress-primary grow" value={entry.progress} max="100">
            {entry.progress}%
          </progress>
          <button
            type="button"
            phx-click={@cancel_event}
            phx-value-entry={@upload.name}
            phx-value-ref={entry.ref}
            aria-label={gettext("cancel")}
            class="btn btn-ghost btn-sm btn-square"
          >
            <.icon name="hero-x-mark" class="w-4 h-4" />
          </button>
        </div>
        <p :for={err <- upload_errors(@upload, entry)} class="text-error text-sm mt-1">
          {AshQuick.LiveView.AttachmentUpload.upload_error_message(err)}
        </p>
      </div>

      <p :for={err <- upload_errors(@upload)} class="text-error text-sm mt-1">
        {AshQuick.LiveView.AttachmentUpload.upload_error_message(err)}
      </p>
    </div>
    """
  end

  defp upload_limits(upload) do
    size = Float.round(upload.max_file_size / (1024 * 1024), 1)

    exts =
      case upload.accept do
        accept when is_binary(accept) ->
          accept |> String.split(",", trim: true) |> Enum.join(", ")

        _any ->
          gettext("any type")
      end

    count =
      if upload.max_entries == 1,
        do: gettext("One file"),
        else: gettext("Up to %{count} at a time", count: upload.max_entries)

    gettext("%{count}, %{size} MB each — %{exts}", count: count, size: size, exts: exts)
  end

  defp entry_icon("video/" <> _), do: "hero-film"
  defp entry_icon("application/pdf"), do: "hero-document"
  defp entry_icon(_client_type), do: "hero-photo"

  ## Label

  @doc """
  Renders a form label.
  """
  attr :for, :string, default: nil
  slot :inner_block, required: true

  def label(assigns) do
    ~H"""
    <label for={@for} class="label text-sm font-medium">
      {render_slot(@inner_block)}
    </label>
    """
  end

  ## Error

  @doc """
  Renders an error message.
  """
  attr :class, :string, default: nil
  slot :inner_block, required: true

  def error(assigns) do
    ~H"""
    <p class={["mt-1 flex gap-2 text-sm text-error", @class]}>
      <.icon name="hero-exclamation-circle-mini" class="mt-0.5 h-5 w-5 flex-none" />
      {render_slot(@inner_block)}
    </p>
    """
  end

  ## Button

  @doc """
  Renders a button.

  ## Examples

      <.button>Send!</.button>
      <.button phx-click="go" class="ms-2">Send!</.button>
  """
  attr :type, :string, default: nil
  attr :class, :string, default: nil
  attr :rest, :global, include: ~w(disabled form name value)

  slot :inner_block, required: true

  def button(assigns) do
    ~H"""
    <button
      type={@type}
      class={[
        "btn btn-primary btn-sm",
        "phx-submit-loading:opacity-75",
        @class
      ]}
      {@rest}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  ## Header

  @doc """
  Renders a page header with a title, and optional subtitle and actions.
  """
  attr :class, :string, default: nil

  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={[
      @actions != [] && "flex items-center justify-between gap-6 p-5",
      @class
    ]}>
      <div>
        <h1 class="text-lg font-semibold leading-8 text-base-content">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="mt-2 text-sm leading-6 text-base-content/70">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex-none ms-auto">{render_slot(@actions)}</div>
    </header>
    """
  end

  ## Neighbour navigation

  @doc """
  Renders a details page's previous and next arrows, with the record's
  position in the list between them: "21 of 45".

  Give it the page's `@neighbours` assign. It draws nothing while that is
  `nil`: the page was opened with no list before it, or the record is not
  in the list's page. See `AshQuick.LiveView.Neighbours`.

  `details_header/1` draws it. A custom `action_read.html.heex` can
  place it anywhere:

      <AshQuick.Components.neighbour_nav neighbours={@neighbours} />

  An arrow with no record to go to is drawn disabled. The counter is left
  out when the list's action does not count.
  """
  attr :neighbours, :any, required: true, doc: "the details page's `@neighbours` assign"
  attr :class, :any, default: nil

  def neighbour_nav(%{neighbours: nil} = assigns), do: ~H""

  def neighbour_nav(assigns) do
    ~H"""
    <nav
      class={["flex items-center gap-1", @class]}
      aria-label={gettext("Neighbouring records")}
      data-neighbours
    >
      <.neighbour_arrow
        direction="previous"
        to={@neighbours.previous}
        label={gettext("Previous record")}
        icon="hero-chevron-left"
      />
      <span
        :if={@neighbours.count}
        class="px-1 text-sm whitespace-nowrap text-base-content/70"
        data-neighbours-position
      >
        {gettext("%{position} of %{count}",
          position: AshQuick.Config.format_number(@neighbours.position),
          count: AshQuick.Config.format_number(@neighbours.count)
        )}
      </span>
      <.neighbour_arrow
        direction="next"
        to={@neighbours.next}
        label={gettext("Next record")}
        icon="hero-chevron-right"
      />
    </nav>
    """
  end

  attr :direction, :string, required: true
  attr :to, :any, required: true
  attr :label, :string, required: true
  attr :icon, :string, required: true

  defp neighbour_arrow(%{to: to} = assigns) when is_binary(to) do
    ~H"""
    <.link
      patch={@to}
      class="btn btn-ghost btn-sm btn-square"
      aria-label={@label}
      data-neighbour={@direction}
    >
      <.icon name={@icon} class="w-5 h-5 rtl:rotate-180" />
    </.link>
    """
  end

  # `:read` is a neighbour on another page of the list, which the click reads.
  defp neighbour_arrow(assigns) do
    ~H"""
    <button
      type="button"
      class="btn btn-ghost btn-sm btn-square"
      aria-label={@label}
      data-neighbour={@direction}
      disabled={@to != :read}
      phx-click={@to == :read && "neighbour"}
      phx-value-direction={@direction}
    >
      <.icon name={@icon} class="w-5 h-5 rtl:rotate-180" />
    </button>
    """
  end

  ## Details pages

  @doc """
  Renders a details page's header: a link back to the list, the record's
  title, who created and last updated it, the record's action buttons, and
  the previous and next arrows.

  The default details page draws it. A custom `action_read.html.heex` draws
  the same header with the page's assigns:

      <AshQuick.Components.details_header
        record={@record}
        scope={@scope}
        base_path={@base_path}
        params={@params}
        neighbours={@neighbours}
        featured={@options.details_featured_actions}
      >
        <:actions>
          <button type="button" phx-click="post_update" class="btn btn-sm">
            Post update
          </button>
        </:actions>
      </AshQuick.Components.details_header>

  The buttons are the record's public update and destroy actions that
  `AshQuick.can?/4` allows, as on the default page. Those named in
  `featured` are buttons, and the rest are in a "More actions" menu. Each
  opens its action as the default page does. So does `action_button/1`.

  The title is the record's display label. The line under it is the
  `bookkeeping` declaration (see `AshQuick`). The slots replace them.
  """
  attr :record, :any, required: true, doc: "the page's `@record`. Its actions open only for it"
  attr :scope, :any, required: true, doc: "the page's scope, `@scope`"

  attr :base_path, :string,
    default: nil,
    doc: "the page's `@base_path`. The back link goes there. No back link when nil"

  attr :params, :any,
    default: nil,
    doc: "the page's `@params`, so the back link opens the list as it was left"

  attr :neighbours, :any, default: nil, doc: "the page's `@neighbours`. See `neighbour_nav/1`"

  attr :featured, :list,
    default: [:update, :destroy],
    doc: "the action names drawn as buttons, such as `@options.details_featured_actions`"

  attr :linker, :any,
    default: nil,
    doc:
      "a function from a record to its details path, from `AshQuick.Nav.Info.details_linker/3`. It links the writers. Built from the scope when nil"

  attr :id, :string,
    default: "details",
    doc: "the header's id. Its menu's id starts with it"

  attr :class, :any, default: nil

  slot :title, doc: "the title, in place of the record's display label"
  slot :subtitle, doc: "the line under the title, in place of who created and updated it"
  slot :actions, doc: "controls of your own, drawn before the record's action buttons"

  def details_header(assigns), do: DetailsView.render_details_header(assigns)

  @doc """
  Renders a button that opens one of the record's actions, as a details
  page's header does. It draws nothing when the actor may not run the
  action on the record (`AshQuick.can?/4`), or when the action is not a
  public update or destroy action.

      <AshQuick.Components.action_button record={@record} action={:resolve} scope={@scope} />

  The click opens the action over the page. So it works only on a QuickView
  details page, for the page's own `@record`. The page refuses a click for
  any other record. An action that sets the resource's `activation`
  attribute to what it already is is not drawn.
  """
  attr :record, :any, required: true, doc: "the page's `@record`. No other record works"
  attr :action, :atom, required: true, doc: "the name of an update or destroy action"
  attr :scope, :any, required: true, doc: "the page's scope, `@scope`"
  attr :class, :any, default: nil, doc: "more classes for the button"

  slot :inner_block, doc: "the button's text, in place of the action's label"

  def action_button(assigns), do: DetailsView.render_action_button(assigns)

  @doc """
  Renders a details page's fields: one row for each, with its label and its
  value as `field_value/1` draws it.

      <AshQuick.Components.details_fields record={@record} scope={@scope} fields={@fields} />

  `@fields` is the page's details fields that the reader may see. A list of
  your own works too, written as under `details: [fields: ...]`. A field
  must be loaded on the record, and the details page loads only its own
  fields.
  """
  attr :record, :any, required: true
  attr :scope, :any, required: true, doc: "the page's scope, `@scope`"

  attr :fields, :list,
    required: true,
    doc: "the fields, such as `@fields` or `[:name, [brand: :name]]`"

  attr :linker, :any,
    default: nil,
    doc:
      "a function from a record to its details path, from `AshQuick.Nav.Info.details_linker/3`. Built from the scope when nil"

  attr :class, :any, default: nil

  def details_fields(assigns), do: DetailsView.render_details_fields(assigns)

  @doc """
  Renders one field's value as the details page draws it.

      <AshQuick.Components.field_value record={@record} field={:status} scope={@scope} />

  `field` is written as under `details: [fields: ...]`: a name, a
  relationship path such as `[brand: :name]`, or either with a `label:` or
  a `widget:`. The value is drawn as on the default page: a date in the
  reader's time zone, a choice by its label, a related record as a link to
  its page, a `sensitive?` value masked, and a value a field policy hides
  as a dash. The field must be loaded on the record.
  """
  attr :record, :any, required: true
  attr :field, :any, required: true, doc: "the field, such as `:status` or `[brand: :name]`"
  attr :scope, :any, default: nil, doc: "the page's scope, `@scope`"

  attr :id, :string,
    default: nil,
    doc:
      "the start of the ids of the value's own elements. An attachment opens a full-size viewer, and a stored map's Raw JSON has a Copy button, only with an id"

  attr :linker, :any,
    default: nil,
    doc:
      "a function from a record to its details path, from `AshQuick.Nav.Info.details_linker/3`. Built from the scope when nil"

  def field_value(assigns), do: DetailsView.render_field_value(assigns)

  @doc """
  Renders the page shown for a record that is not there, or that the
  reader may not read.

  A custom `action_read.html.heex` gets `@record` as `nil` then. It can
  draw the default page's not-found page:

      <AshQuick.Components.not_found :if={is_nil(@record)} />
  """
  def not_found(assigns), do: DetailsView.render_not_found(assigns)

  ## Action forms

  @doc """
  Renders a form's fields as the built-in create, update and destroy forms
  draw them: each field's input with its label, help and errors, pickers
  for related records, sub-forms with their Add and remove buttons, and the
  QuickView's `form: [widgets: ...]`.

  A custom `action_<name>.html.heex` form template can draw some fields,
  then content of its own, then the rest:

      <AshQuick.Components.simple_form
        for={@form}
        id="order-form"
        phx-change="validate"
        phx-submit="save"
        form_title={@page_title}
      >
        <AshQuick.Components.form_fields
          form={@form}
          state={@ash_quick_form_state}
          scope={@scope}
          uploads={@uploads}
          only={[:customer, :lines]}
        />
        <.order_summary form={@form} />
        <AshQuick.Components.form_fields
          form={@form}
          state={@ash_quick_form_state}
          scope={@scope}
          uploads={@uploads}
          except={[:customer, :lines]}
          title="Delivery"
        />
        <:actions>
          <AshQuick.Components.cancel_button background={@ash_quick_background} />
        </:actions>
      </AshQuick.Components.simple_form>

  Every group sits inside the one form, so the save takes the values of all
  of them. The form's events (`"validate"`, `"save"`, `"add-form"`,
  `"remove-form"`) are the page's own.

  The fields follow the form state: a field that `adjust_form/2` hides is
  not drawn, and a disabled one shows its value. A field that a field
  policy or `read_only_fields` keeps from this actor's form is not drawn
  either. A name in `only` or `except` that the action does not take
  raises an `ArgumentError`.
  """
  attr :form, :any, required: true, doc: "the page's `@form`"

  attr :state, :any,
    required: true,
    doc: "the form's `AshQuick.FormState`, `@ash_quick_form_state`"

  attr :scope, :any, required: true, doc: "the page's scope, `@scope`"
  attr :uploads, :any, default: nil, doc: "the page's `@uploads`. Attachment fields need it"

  attr :only, :list,
    default: nil,
    doc: "the names of the fields to draw, in the form's order. All when nil"

  attr :except, :list, default: [], doc: "the names of fields not to draw"
  attr :title, :string, default: nil, doc: "drawn above the fields"

  def form_fields(assigns), do: FormView.render_form_fields(assigns)

  @doc """
  Renders the Cancel button of the built-in forms. It goes back to the page
  under the action's modal, or the page a full-page action was opened from.
  It draws nothing when there is no such page.

      <AshQuick.Components.cancel_button background={@ash_quick_background} />

  It is a button, not a link, so LiveView disables it while the form saves.
  """
  attr :background, :map, required: true, doc: "the page's `@ash_quick_background`"
  attr :class, :any, default: nil, doc: "more classes for the button"

  def cancel_button(assigns), do: FormView.cancel_link(assigns)

  ## Simple Form

  @doc """
  Renders a simple form.

  ## Examples

      <.simple_form for={@form} phx-change="validate" phx-submit="save">
        <.input field={@form[:email]} label="Email"/>
        <:actions>
          <.button>Save</.button>
        </:actions>
      </.simple_form>
  """
  attr :for, :any, required: true, doc: "the datastructure for the form"
  attr :as, :any, default: nil, doc: "the server side parameter to collect all input under"

  attr :rest, :global,
    include: ~w(autocomplete name rel action enctype method novalidate target multipart),
    doc: """
    the arbitrary HTML attributes to apply to the form tag. Give it an `id`: the
    hook that locks the form's controls while it submits needs one
    """

  attr :form_title, :string, default: nil

  attr :form_subtitle, :string,
    default: nil,
    doc: "drawn under the title, such as the name of the record the form edits"

  slot :inner_block, required: true
  slot :actions, doc: "the slot for form actions, such as a submit button"
  attr :submit_label, :string, default: nil, doc: "Submit button label"

  def simple_form(assigns) do
    ~H"""
    <section>
      <div class="py-8 px-4 mx-auto max-w-2xl md:max-w-screen-xl lg:py-16">
        <h2 :if={@form_title} class="mb-4 text-xl font-bold text-base-content">
          {@form_title}
        </h2>
        <p :if={@form_subtitle} class="-mt-2 mb-4 font-medium text-base-content/70">
          <span dir={AshQuick.LiveView.Components.FieldValue.text_dir(@form_subtitle)}>{@form_subtitle}</span>
        </p>
        <.form
          :let={f}
          for={@for}
          as={@as}
          phx-hook={@rest[:id] && "AshQuick.Components.SubmitLock"}
          {@rest}
        >
          <div class="grid gap-4 sm:grid-cols-2 sm:gap-6">
            {render_slot(@inner_block, f)}
          </div>

          <%!-- The label stays, unseen, so the button keeps its width under the
          spinner and its accessible name. It keeps its colour too, which
          daisyUI would grey out once LiveView disables it: it reads as working,
          not as unavailable. --%>
          <button
            type="submit"
            class="btn btn-primary mt-4 sm:mt-6 phx-submit-loading:bg-(--btn-color) phx-submit-loading:text-(--btn-fg)"
          >
            <span class="phx-submit-loading:opacity-0">{@submit_label || gettext("Save")}</span>
            <span
              class="loading loading-spinner loading-sm absolute hidden phx-submit-loading:inline-block"
              aria-hidden="true"
            />
          </button>
          {render_slot(@actions)}
        </.form>
      </div>
    </section>
    <%!-- LiveView makes a submitting form's inputs read-only, which a browser
    ignores for a checkbox, a radio or a select, and `AshQuick.LiveView.Picker`
    (`[data-aq-picker]`) changes its value through its keys. A value changed
    now would be validated after a successful run has closed the modal, so
    while the form loads this refuses what would change one. Bundled into the
    host's app.js rather than inline, so a strict CSP lets it run. --%>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".SubmitLock">
      const loading = form => form.classList.contains("phx-submit-loading")
      const toggle = el => el instanceof HTMLInputElement && (el.type === "checkbox" || el.type === "radio")
      const picker = el => el instanceof HTMLSelectElement || !!el.closest?.("[data-aq-picker]")

      export default {
        mounted() {
          this.onClick = e => {
            if (loading(this.el) && toggle(e.target)) e.preventDefault()
          }

          // Tab still moves on; every other key would change the value.
          this.onKeydown = e => {
            if (!loading(this.el) || e.key === "Tab") return
            if (!toggle(e.target) && !picker(e.target)) return
            e.preventDefault()
            e.stopPropagation()
          }

          this.el.addEventListener("click", this.onClick, true)
          this.el.addEventListener("keydown", this.onKeydown, true)
        },
        destroyed() {
          this.el.removeEventListener("click", this.onClick, true)
          this.el.removeEventListener("keydown", this.onKeydown, true)
        }
      }
    </script>
    """
  end

  ## Input

  @doc """
  Renders an input with label and error messages.

  Pass a `Phoenix.HTML.FormField` as `field`, and the input takes its name,
  id and value from it. Or pass these attributes yourself.

  ## Types

  This function accepts every HTML input type. Also:

    * `type="select"` renders a `<select>` tag
    * `type="checkbox"` is only for boolean values

  ## Examples

      <.input field={@form[:email]} type="email" />
      <.input name="my-input" errors={["oh no!"]} />
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file hidden month number password
               range radio search select tel text textarea time url week)

  attr :field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []

  attr :help, :string,
    default: nil,
    doc:
      "help text drawn under the input, which its `aria-describedby` names (`AshQuick.Labels.help/3`)"

  attr :class, :any,
    default: nil,
    doc: "classes added to the input's own, on every type, such as a number's alignment"

  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2"
  attr :multiple, :boolean, default: false, doc: "the multiple flag for select inputs"

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  slot :inner_block

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, AshQuick.LiveView.FieldErrors.for_field(field))
    |> assign_new(:name, fn -> if assigns.multiple, do: field.name <> "[]", else: field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(%{type: "checkbox", value: value} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn -> Phoenix.HTML.Form.normalize_value("checkbox", value) end)

    # The form's submit lock blocks the click and Space. The pointer-events
    # class covers a host that has not imported the hook.
    ~H"""
    <div class="sm:col-span-2">
      <label class="flex items-center gap-4 text-sm leading-6 cursor-pointer phx-submit-loading:pointer-events-none">
        <input type="hidden" name={@name} value="false" />
        <input
          type="checkbox"
          id={@id}
          name={@name}
          value="true"
          checked={@checked}
          class={["checkbox checkbox-primary checkbox-sm", @class]}
          {FieldHelp.describe_attrs(@id, @help, @errors)}
          {@rest}
        />
        {@label}
      </label>
      <FieldHelp.help id={@id} text={@help} />
      <div :if={@errors != []} id={errors_id(@id)}>
        <.error :for={msg <- @errors}>{msg}</.error>
      </div>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class="sm:col-span-2">
      <.label for={@id}>{@label}</.label>
      <span :if={@rest[:required]} class="text-error"> &ast;</span>
      <select
        id={@id}
        name={@name}
        class={[
          "select w-full phx-submit-loading:pointer-events-none",
          @errors != [] && "select-error",
          @class
        ]}
        multiple={@multiple}
        {FieldHelp.describe_attrs(@id, @help, @errors)}
        {@rest}
      >
        <option :if={@prompt} value="">{@prompt}</option>
        {Phoenix.HTML.Form.options_for_select(@options, @value)}
      </select>
      <FieldHelp.help id={@id} text={@help} />
      <div :if={@errors != []} id={errors_id(@id)}>
        <.error :for={msg <- @errors}>{msg}</.error>
      </div>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class="sm:col-span-2">
      <.label for={@id}>{@label}</.label>
      <span :if={@rest[:required]} class="text-error"> &ast;</span>
      <textarea
        id={@id}
        name={@name}
        class={[
          "textarea w-full",
          @errors != [] && "textarea-error",
          @class
        ]}
        {FieldHelp.describe_attrs(@id, @help, @errors)}
        {@rest}
      ><%= Phoenix.HTML.Form.normalize_value("textarea", @value) %></textarea>
      <FieldHelp.help id={@id} text={@help} />
      <div :if={@errors != []} id={errors_id(@id)}>
        <.error :for={msg <- @errors}>{msg}</.error>
      </div>
    </div>
    """
  end

  def input(assigns) do
    ~H"""
    <div class="sm:col-span-2">
      <.label for={@id}>{@label}</.label>
      <span :if={@rest[:required]} class="text-error"> &ast;</span>
      <input
        type={@type}
        name={@name}
        id={@id}
        value={Phoenix.HTML.Form.normalize_value(@type, @value)}
        class={[
          "input w-full phx-submit-loading:pointer-events-none",
          @errors != [] && "input-error",
          @class
        ]}
        {FieldHelp.describe_attrs(@id, @help, @errors)}
        {@rest}
      />
      <FieldHelp.help id={@id} text={@help} />
      <div :if={@errors != []} id={errors_id(@id)}>
        <.error :for={msg <- @errors}>{msg}</.error>
      </div>
    </div>
    """
  end

  @doc """
  A timestamp input that says which zone its time is typed in.

  A `datetime-local` input names no zone, and Ash casts its value as UTC.
  This component draws one beside a zone picker. A JS hook joins the two
  into one timestamp with its offset, in a hidden input that has the
  field's own name. Ash casts it like any other timestamp. So the component
  works in any form, including a custom template or a page of the host, and
  the action needs no change.

  The picker starts at `timezone`, which is normally the reader's zone
  (`AshQuick.Scope.timezone(@scope)`). It offers the zones that
  `config :ash_quick, timezones:` allows (`AshQuick.Timezones.options/1`).
  With only one zone, which is the default, no picker is drawn, and the
  time is typed in that zone. The hidden input starts at the form's value,
  to the microsecond. So a field nobody touches posts back exactly what the
  record holds.

      <.zoned_datetime_input
        field={@form[:starts_at]}
        timezone={AshQuick.Scope.timezone(@scope)}
        label="Starts at"
      />

  The time and the zone are posted as `<field>__local` and `<field>__zone`
  beside the field. An Ash form leaves these two out of the action's input.
  A QuickView reads them to keep what was picked across a re-render, and
  marks the field as used when one of them changes
  (`AshQuick.LiveView.FieldErrors`).
  """
  attr :field, Phoenix.HTML.FormField, required: true
  attr :timezone, :string, required: true, doc: "the zone the picker starts at"
  attr :id, :string, default: nil
  attr :label, :string, default: nil
  attr :required, :boolean, default: false

  attr :help, :string,
    default: nil,
    doc: "help text drawn under the input, which its `aria-describedby` names"

  attr :rest, :global, include: ~w(disabled readonly min max phx-debounce)

  def zoned_datetime_input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    params = field.form.params || %{}
    name = to_string(field.field)
    # The picked zone, else the reader's. A zone the picker does not offer is
    # not used.
    zone =
      Enum.find([params[name <> "__zone"], assigns.timezone], &AshQuick.Timezones.allowed?/1) ||
        AshQuick.Config.timezone()

    # The stored instant as wall time in the zone.
    local = AshQuick.LiveView.LocalDatetime.to_local(field.value, zone)

    assigns =
      assign(assigns,
        id: assigns.id || field.id,
        name: field.name,
        local_name: Phoenix.HTML.Form.input_name(field.form, name <> "__local"),
        zone_name: Phoenix.HTML.Form.input_name(field.form, name <> "__zone"),
        local: local,
        instant: AshQuick.LiveView.LocalDatetime.instant(field.value),
        zone: zone,
        zones: AshQuick.Timezones.options(zone),
        errors: AshQuick.LiveView.FieldErrors.for_select(field)
      )

    ~H"""
    <div class="sm:col-span-2" id={"#{@id}-zoned"} phx-hook=".ZonedDatetime">
      <.label for={@id}>{@label}</.label>
      <span :if={@required} class="text-error"> &ast;</span>
      <div class="flex gap-2">
        <input
          type="datetime-local"
          id={@id}
          name={@local_name}
          value={@local}
          step="1"
          required={@required}
          data-local
          class={[
            "input min-w-0 flex-1 phx-submit-loading:pointer-events-none",
            @errors != [] && "input-error"
          ]}
          {FieldHelp.describe_attrs(@id, @help, @errors)}
          {@rest}
        />
        <select
          :if={match?([_, _ | _], @zones)}
          id={"#{@id}-zone"}
          name={@zone_name}
          aria-label={gettext("Time zone")}
          data-zone
          class="select w-auto max-w-48 phx-submit-loading:pointer-events-none"
        >
          <option :for={{label, zone} <- @zones} value={zone} selected={zone == @zone}>
            {label}
          </option>
        </select>
      </div>
      <%!-- One zone allowed is nothing to pick, yet the hook still reads the
      time in it. --%>
      <input
        :if={!match?([_, _ | _], @zones)}
        type="hidden"
        name={@zone_name}
        value={@zone}
        data-zone
      />
      <input type="hidden" name={@name} value={@instant} data-instant />
      <AshQuick.LiveView.FieldErrors.used_marker field={@field} />
      <FieldHelp.help id={@id} text={@help} />
      <div :if={@errors != []} id={errors_id(@id)}>
        <.error :for={msg <- @errors}>{msg}</.error>
      </div>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".ZonedDatetime">
      // A wall time and a zone, as the instant they mean. The time is read the
      // way the server reads one: a wall time the zone skips (a spring-forward
      // gap) is the first instant after it, and one it repeats is the earlier.
      // A zone this browser cannot load reads as UTC. The zone is the
      // picker's, or the hidden input's when one zone is allowed.
      const formatters = new Map()

      function formatter(zone) {
        if (!formatters.has(zone)) {
          formatters.set(zone, new Intl.DateTimeFormat("en-US", {
            timeZone: zone, hourCycle: "h23", year: "numeric", month: "numeric",
            day: "numeric", hour: "numeric", minute: "numeric", second: "numeric"
          }))
        }
        return formatters.get(zone)
      }

      function utc(year, month, day, hour, minute, second) {
        const date = new Date(0)
        date.setUTCFullYear(year, month - 1, day)
        date.setUTCHours(hour, minute, second, 0)
        return date.getTime()
      }

      // How far the zone's clock is ahead of UTC at `at`, a whole second.
      function offset(at, zone) {
        const p = {}
        for (const {type, value} of formatter(zone).formatToParts(new Date(at))) p[type] = Number(value)
        return utc(p.year, p.month, p.day, p.hour, p.minute, p.second) - at
      }

      const DAY = 864e5

      function toInstant(local, zone) {
        const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?$/.exec(local)
        // Empty, or what the input will not parse: the action refuses it.
        if (!m) return local
        const wall = utc(+m[1], +m[2], +m[3], +m[4], +m[5], +(m[6] || 0))
        let at
        try {
          const offsets = [...new Set([-DAY, 0, DAY].map(d => offset(wall + d, zone)))]
          const fits = offsets.map(o => wall - o).filter(u => offset(u, zone) === wall - u)
          at = fits.length ? Math.min(...fits) : gapEnd(wall, offsets, zone)
        } catch (_unknownZone) {
          at = wall
        }
        return new Date(at).toISOString().replace(".000Z", "Z")
      }

      // The instant the clock jumps over `wall`: between the wall time read
      // in the offset after the jump and in the one before it.
      function gapEnd(wall, offsets, zone) {
        let lo = wall - Math.max(...offsets)
        let hi = wall - Math.min(...offsets)
        const before = offset(lo, zone)
        while (hi - lo > 1000) {
          const mid = lo + Math.floor((hi - lo) / 2000) * 1000
          if (offset(mid, zone) === before) lo = mid
          else hi = mid
        }
        return hi
      }

      export default {
        mounted() {
          this.onEdit = e => {
            if (e.target.matches?.("[data-local], [data-zone]")) this.compose()
          }
          // On the element, so it runs before LiveView's listener on the
          // window reads the form.
          this.el.addEventListener("input", this.onEdit)
          this.el.addEventListener("change", this.onEdit)
        },
        // A re-render answering an earlier post can put back the instant that
        // post held while the time is still being typed; the typing wins.
        updated() {
          if (document.activeElement === this.el.querySelector("[data-local]")) this.compose()
        },
        compose() {
          const local = this.el.querySelector("[data-local]").value
          const zone = this.el.querySelector("[data-zone]").value
          this.el.querySelector("[data-instant]").value = toInstant(local, zone)
        }
      }
    </script>
    """
  end

  ## Error translation

  @doc """
  Turns an error tuple into text.

  With no translator configured, it puts the values into the message:

      iex> AshQuick.Components.translate_error(
      ...>   {"should be at least %{count} characters", [count: 3]}
      ...> )
      "should be at least 3 characters"

  To translate messages, configure an error translator:

      config :ash_quick,
        error_translator: {MyAppWeb.CoreComponents, :translate_error}
  """
  # Shared with the flash path. It also handles a value with no `String.Chars`,
  # such as the `%Regex{}` in a `validate match/2` error.
  def translate_error({msg, opts}), do: AshQuick.LiveView.ActionErrors.translate(msg, opts)

  # The id of the box an input's errors are drawn in. The input's
  # `aria-describedby` names it (`FieldHelp.describe_attrs/3`).
  defp errors_id(nil), do: nil
  defp errors_id(id), do: "#{id}-errors"
end
