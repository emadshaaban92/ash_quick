defmodule AshQuick.LiveView.QuickView do
  @moduledoc """
  Turns a module into a LiveView with list, details, create, update and
  destroy pages for one Ash resource.

      defmodule MyAppWeb.ProductLive.Quick do
        use AshQuick.LiveView.QuickView,
          resource: MyApp.Catalog.Product,
          list: [
            fields: [:code, :name, :price, :quantity],
            new_action_label: "Add Product"
          ],
          details: [
            fields: [:code, :name, :description, :price, :quantity, :inserted_at]
          ]
      end

  ## Router setup

  Declare the routes with `AshQuick.LiveView.Router.quick_view/3`. QuickView
  sets no layout, so set one on the `live_session`:

      import AshQuick.LiveView.Router

      live_session :my_session, layout: {MyAppWeb.Layouts, :app} do
        quick_view "/products", ProductLive.Quick
      end

  The path is declared only in the router. The view reads it from the route
  as the `@base_path` assign.

  ## Options

    * `:resource` — Required. The Ash resource module.
    * `:sort_by` — The default sort of the list, such as `[name: :asc]`. A
      column the visitor sorts by (see `:sortable`) comes before it, and
      `:sort_by` then orders the rows that are equal in that column. A
      `sensitive?` field does not compile here, because the order of the
      rows would give its hidden value away.
    * `:load` — Extra fields or relationships to load on every query.
    * `:base_filter` — An Ash expression applied to every list query.
    * `:sidebar` — Whether to show the navigation sidebar. Defaults to
      `true`.
    * `:filters` — Fixed filters, each with a checkbox in the list's Filter
      menu. A ticked one shows above the list as a chip. A list of maps
      with the string keys `"name"`, `"label"` and `"expression"`. The
      expression is anything `Ash.Query.filter/2` takes: an
      `Ash.Expr.expr(...)`, or the map form.

          filters: [
            %{
              "name" => "needs_review",
              "label" => "Needs review",
              "expression" =>
                Ash.Expr.expr(state == :pending or latest_request.state == :pending)
            },
            %{
              "name" => "active",
              "label" => "Active",
              "expression" => %{"active" => %{"eq" => true}}
            }
          ]
    * `:export_fields` — The fields in Excel and CSV exports. Defaults to
      the list's `:fields`, and then to all the resource's attributes. An
      embedded resource is written as the JSON of its public attributes,
      with each `sensitive?` one masked.
    * `:liveness_options` — Settings for live updates. A view is live when
      its resource publishes (see "Liveness" in `AshQuick`). The topics come
      from `AshQuick.Topics`.
      * `:recursive?` — `true` (the default) also listens to every related
        record that was loaded, so the page updates when a value it shows
        changes. `false` listens only to the rows of the list, or to the
        record of a details page.
      * `:extra_records` — A function that takes the loaded result and
        returns more records, or `{resource, id}` pairs, to listen to. Use
        it for a value that comes from no loaded record, such as an
        aggregate.
      * `:refetch_window` — The least time between two reloads, in
        milliseconds. Defaults to `AshQuick.Config.refetch_window/0`.
      * `:subscribe` — A function that takes the loaded result and returns
        the topics. It replaces the topics AshQuick would pick.
      * `:pub_sub` — A PubSub module. Defaults to the endpoint.

  ### List options (under `:list`)

    * `:fields` — The columns of the list. A field is an atom (`:name`) or a
      path through relationships (`[seller: :name]`). Defaults to all the
      resource's attributes. A relationship on its own (`:seller`) shows the
      related record's display label. An embedded resource, or a list of
      them, shows its public attributes the way a stored map is shown (see
      `AshQuick.LiveView.StoredMap`), with each `sensitive?` one masked.
    * `:load` — Extra fields or relationships to load for the list only.
      Added to the top-level `:load`.
    * `:default_action` — The read action the list uses. Defaults to the
      resource's lookup action (`AshQuick.Info.lookup_action/1`). It is
      checked when the QuickView compiles: it must take the resource's
      search argument, accept `nil` for it, and declare `pagination` with a
      `default_limit`.
    * `:new_action_label` — The label of the New button, such as
      `"Add Product"`. Left out, the button has a default label.
    * `:bulk_actions` — The actions menu for selected rows. A list, or a
      function `(socket -> list)` when the menu depends on the visitor.
      Each item is one of:
      * the name of a public update or destroy, which runs over every
        selected row. It is shown when `AshQuick.can?/4` allows it under
        `:ash_quick_list_bulk`.
      * a custom item: `%{title: ..., func: %JS{}}` or
        `%{title: ..., link: path}`

      The menu is this list, in this order. Left out, the menu is every
      public update and destroy that takes no input. A name that is not a
      public update or destroy is refused. So is an action that takes an
      upload, or an input that a form draws as sub-forms: an embed, or
      related records the action manages. A list is checked when the
      QuickView compiles, and a function's result when the menu is built.
    * `:sortable` — The columns a visitor can sort by with a click on the
      header: `[:name, :inserted_at, [seller: :name]]`.
      * Each must be one of the list's `:fields`, and a public attribute,
        aggregate or expression calculation. It can be on the resource or
        reached through public to-one relationships. Anything else does not
        compile.
      * Left out, every list column that passes this check is sortable. A
        field or relationship with `sortable? false` is not.
      * A `sensitive?` field is never sortable.
      * A sort by a column with no index reads the whole table. For a large
        table, name the indexed columns, or pass `[]` for none.
      * The list sorts by one column at a time. The URL carries it as
        `?sort=name` or `?sort=-name`, and the export follows it.
      * A custom list template gets the column names as `@sortable`.
    * `:filterable` — The fields the filter form offers, in this order:
      `[:number, :placed_at, :status]`.
      * Each must be a field the form can offer: a public, `filterable?`
        attribute, aggregate or calculation of a type the form has a row
        for. It does not have to be a list column.
      * These are never offered: a `belongs_to`'s source attribute, a
        `sensitive?` field, a field that can be filtered by simple equality
        only, and a calculation without `expression/2`.
      * An entry can name such a field of a related resource, one step away
        through a public `belongs_to`: `[:number, customer: :name]`. The
        form lists it as "Customer › Name", a link names it
        `customer.name`, and Ash applies the customer's read policies to
        the filter.
      * An entry can also name a relationship on its own, to filter by the
        related records themselves: a `belongs_to` (`:brand`), a
        `has_many` or `many_to_many` (`:tags`), or a `belongs_to` reached
        through one of those (`[tags: :group]`). See the
        [Lists guide](lists.md).
      * Any other entry does not compile. That includes a field reached
        through a to-many relationship, and a longer path.
      * Left out, the form offers every field of the resource that it can,
        and no related field. `:defaults` in the list stands for those
        fields, in their order, so `[:defaults, customer: :name]` adds one
        related field to them. A field named before `:defaults` comes
        first. A field that is itself named `:defaults` is offered only
        through the marker.
      * Field policies still narrow the fields for each visitor. A related
        field follows its own resource's field policies. A visitor left
        with none sees no filter button.
      * A filter on a column with no index reads the whole table. For a
        large table, name the indexed fields, or pass `[]`, which removes
        the filter button.
      * A link that filters on any other field has that filter dropped, and
        a flash says the filter could not be applied.
      * A custom list template gets the option as `@filterable`. It is `nil`
        when the option is left out. A related field is
        `{relationship, field}` and the marker is `:defaults`.

  ### Details options (under `:details`)

    * `:fields` — The fields of the details page. Same format as the list's.
    * `:load` — Extra fields or relationships to load for the details page
      only. Added to the top-level `:load`.
    * `:default_action` — The read action the details page uses. An update
      form and a destroy confirmation read their record through it too.
      Defaults to `:read`, or to the primary read when the resource has no
      read action with that name.
    * `:featured_actions` — The action names shown as buttons in the details
      header. Every other action the visitor may run goes in a "More
      actions" menu. Defaults to `[:update, :destroy]`.

  ### Form options (under `:form`)

    * `:widgets` — A map of `field_name => (assigns -> rendered)` that
      changes how single fields are drawn in forms:

          form: [widgets: %{images: &__MODULE__.gallery/1}]

  A form's fields come from the action's accepted attributes and arguments.
  A widget changes only how a field is drawn. It cannot add a field. Create
  and update forms share the map, so check `@form.action` in the widget if
  they differ.

  The key is the field's name as QuickView sees it. For a `belongs_to` that
  is the relationship (`:brand`), not the source attribute (`:brand_id`).
  Only the action's own fields are matched. Fields inside a sub-form use the
  built-in inputs.

  The widget is a function component. It gets the assigns the built-in
  inputs get:

    * `@field` — the Ash attribute, argument or relationship
    * `@phx_field` — the `Phoenix.HTML.FormField`
    * `@form` — the `AshPhoenix.Form`
    * `@uploads`, `@scope` and `@resource`
    * `@help` — the field's help text (`AshQuick.Labels.help/3`), or `nil`

  It draws its own inputs, help and errors.
  `<AshQuick.Components.input help={@help} />` shows the help and points
  the input's `aria-describedby` at it.

  A widget that draws a `:map` field as several inputs gets LiveView's
  `_unused_<key>` and AshQuick's `_used_<key>` in the map while the form
  validates. See "A map drawn as several inputs" in the
  [Forms guide](forms.md).

  A widget wins over the input that `config :ash_quick, form_inputs:` names
  for the field's type (see `AshQuick.FormInput`).

  A widget can push its own events. An event name QuickView does not handle
  reaches your module's own `handle_event/3`. These names are taken, and a
  widget that pushes one of them does not get the event:

    * by the form: `"validate"`, `"save"`, `"add-form"`, `"remove-form"`,
      `"cancel-upload"`, `"remove-attachment"`
    * by the page under the modal: `"search"`, `"page_size"`, `"new_click"`,
      `"export"`, `"close-export-modal"`, `"bulk_action"`,
      `"bulk_validate"`, `"bulk_save"`, `"bulk_close"`, `"row_actions_open"`,
      `"row_action_click"`, `"toggle-filter"`, `"table-form-change"`,
      `"reload_list"`, `"cell_filter_open"`, `"cell_filter"`,
      `"remove_filter_chip"`, `"open_custom_filter"`, `"neighbour"`, and
      every name that starts with `"saved_filter_"`

  A widget that needs to act on one of the form's events uses an event name
  of its own and calls the `AshPhoenix.Form` function itself.

  ## Which page a URL shows

    * no id and a read action: the **list**
    * an id and a read action: the **details page**
    * no id and a create action: the **create form**, in a modal over the
      list
    * an id and an update or destroy action: the **action modal** over the
      record's page. It is a form when the action takes input, and a
      confirmation when it takes none.

  An action the resource declares `full_page` shows the same form or
  confirmation as a page of its own (see "Full-page actions" below).

  The action comes from, in this order:

  1. the `action` URL parameter
  2. the route: `/create` means the `:create` action
  3. the default action: the list's `:default_action`, or the details'

  The id comes from the path only. So does the action when there is an id.
  The query's `?action=` is read only on the list and `/create` URLs, to
  reach a second list or a second create action. It must fit the routes
  `quick_view/3` serves: a create needs the `:create` route and a list the
  `:index` route. A URL for a page that is not served shows not found. A
  query `?id=` is dropped, and so is `?action=` when there is an id.

  ## Actions open in a modal

  A create, an update or a destroy opens in a modal over the page it was
  opened from. It is a form for an action that takes input, and a
  confirmation for one that takes none. The page underneath is a snapshot of
  the list or details page the visitor was on, with its search, filters and
  page. Opened with no page before it, from a link or a refresh, the action
  opens over the record's details page, or over the list for a create.

  Closing the modal goes back to that page. So does a successful run, with
  two exceptions: a create goes on to the record it made, and a destroy
  opened over the record it destroyed goes to the list.

  ### While the action runs

  The button that ran the action shows a spinner. Until the answer comes
  back, the modal cannot be closed or edited: the ✕, Cancel and every other
  button are disabled, text is read-only, and the other controls ignore
  clicks and keys. If the run is refused, the modal works again and keeps
  its values.

  The form's `AshQuick.Components.SubmitLock` hook does part of this. It is
  a colocated hook, which `withAshQuick` registers (see the
  [Installation guide](installation.md)).

  In a custom `action_<name>.html.heex`:

    * The ✕ is locked for you.
    * `AshQuick.Components.simple_form/1`, given an `id`, has the hook and
      the Save spinner.
    * `AshQuick.Components.input/1` and
      `AshQuick.Components.attachment_dropzone/1` ignore the pointer
      themselves.
    * LiveView disables every `<button>` of a submitting form and makes its
      text inputs read-only.
    * A template with its own `<.form>` adds the hook with an `id` and
      `phx-hook="AshQuick.Components.SubmitLock"`.
    * For other markup, put `phx-submit-loading:pointer-events-none` on
      anything a click could change. Make a link that leaves or changes the
      form a `<button type="button">`, because a link can still be reached
      from the keyboard.

  ### Policies

  A control is shown where `AshQuick.can?/4` allows it. However the modal is
  opened, by the control, an event sent by hand or a typed URL, the action
  runs with `AshQuick.form_source/0`. So a policy on one of
  `AshQuick.surface_sources/0` hides a control. A policy that must refuse
  the run names the form source, or the action uses a validation.

  ### Form stages

  The form tells the action's changes what it is doing, in the changeset's
  context:

    * `AshQuick.form_build_stage/0` — once, when the form opens
    * `AshQuick.form_validate_stage/0` — on every `phx-change` and upload
    * `AshQuick.form_submit_stage/0` — on the submit

  `AshQuick.form_stage/1` reads it, and it is `nil` for any other caller. So
  a change can fill in an argument when the form opens and then leave it to
  the person. See `AshQuick.form_build_stage/0` for the limits.

  ### Full-page actions

  A form too big for a modal opens as a page of its own when the resource
  says so:

      ash_quick do
        forms do
          full_page [:register]
        end
      end

  The action is reached like any other: the list's New button, a row's
  actions and a details page's buttons lead to its URL. The page shows the
  form inside the usual layout, with no page underneath. It goes back where
  the modal would. An update's form names the record under its title.
  Policies, form stages, the locked submit and custom templates work the
  same. A bulk run of the action still opens in the modal.

  ### Bulk actions

  A bulk action opens the same modal over the list and keeps the selection.
  It is a confirmation that says how many rows it applies to, or a form
  whose values apply to every selected row. The form checks the values
  themselves: each is cast to its type, and each required one must be
  present. Anything that depends on a record is checked by the run.

  The form takes plain inputs only. It is not built over a record, so it
  cannot draw sub-forms, and an upload belongs to one record. It reads what
  is typed as the action's own form does: a blank `sensitive?` input, for
  example, keeps each row's value.

  Closing it, with ✕ or Cancel, leaves the list and its selection as they
  were. The run takes the selected rows the list still holds, with
  `AshQuick.form_source/0`. A row it did not write stays selected and is
  reported.

  ## URL correction

  No query string is refused. For anything that does not parse, the page
  uses a value it can show. At the first render, the URL is corrected to
  match what the page did. A visitor with `?limit=100000` lands on the list
  action's `max_page_size` (`?limit=250` with Ash's default). The patch uses
  `replace: true`, so Back still goes where the visitor came from.

    * Only the keys QuickView knows are kept, so a query param of your own
      is dropped from the URL. Keep such state in the session or in assigns.
    * Only the query is corrected, never the path. That covers `?action=`
      and an id the URL percent-encodes.
    * A URL that names an action the resource does not have is left as
      typed, and shows not found.
    * A URL that a lifecycle hook has redirected is left alone.

  A URL that needs correction runs its read action twice: once on the way
  in, and once after the patch.

  ## Previous and next on a details page

  A details page opened from a list keeps the list's query in its URL, and
  the list's page of rows. Its header draws two arrows and a counter, such
  as "21 of 45", that step through that list. An arrow at the edge of the
  page reads the next page of the list. "Back to list" then opens the page
  the visitor is on.

  The rows are a snapshot: they are not read again while a details page is
  open. A details page opened with no list before it, by a reload or a
  link from another page, shows no arrows. The counter needs a total, so it
  is left out when the list's action declares `countable false`.

  A custom `action_read.html.heex` places the arrows with
  `<AshQuick.Components.neighbour_nav neighbours={@neighbours} />`. Your own
  event can move to a neighbour with
  `AshQuick.LiveView.Neighbours.neighbour_path/3`. See
  `AshQuick.LiveView.Neighbours`.

  ## Custom action templates

  To draw an action yourself, put a template named `action_<name>.html.heex`
  in the same directory as the QuickView module:

      lib/my_app_web/live/orders/
      ├── order_quick.ex           # the QuickView module
      └── action_read.html.heex    # the details page of the :read action

  The template has every socket assign, including `@record`, `@resource`,
  `@base_path`, `@params`, `@scope` and `@options`. A details page also has
  `@fields` and `@neighbours`. `Phoenix.LiveView.JS` is aliased as `JS`.

  A QuickView imports no components. Call one of `AshQuick.Components` with
  its module name, such as `<AshQuick.Components.icon name="hero-check" />`.
  To write `<.icon>`, import what you use in the QuickView module:

      defmodule MyAppWeb.ExampleLive.Index do
        use AshQuick.LiveView.QuickView, ...
        import AshQuick.Components, only: [icon: 1, button: 1]
      end

  Components of your own application work the same way: call them with
  their module name, or import them in the QuickView module.

  A custom form template is used only when the actor may run the action.
  Otherwise the page shows the built-in "forbidden" panel.

  Draw a timestamp with `AshQuick.Components.zoned_datetime_input/1`. It
  shows the time in the reader's time zone and posts the right instant:

      <AshQuick.Components.zoned_datetime_input
        field={f[:starts_at]}
        timezone={AshQuick.Scope.timezone(@scope)}
        label="Starts at"
      />

  ### A custom form

  A form's template also has `@form`, `@uploads`, `@ash_quick_background`
  and `@ash_quick_form_state`, the form's `AshQuick.FormState`.
  `AshQuick.Components` has the built-in form's parts, so a template can
  draw some fields, then content of its own, then the rest:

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
        <p class="sm:col-span-2">Lines: {length(@form.forms[:lines] || [])}</p>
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

  `AshQuick.Components.form_fields/1` draws fields as the built-in form
  does, and follows the form state. Every group is part of the one form,
  so the save takes the values of all of them. The save takes what the
  template posts: a field that no group draws posts nothing.
  `AshQuick.Components.cancel_button/1` goes back to the page under the
  modal.

  An error on a field that the template does not draw is not shown. See
  "Errors" in the [Forms guide](forms.md).

  ### A custom details page

  `AshQuick.Components` has the default details page's parts, so a custom
  `action_read.html.heex` can draw them where it wants:

      <AshQuick.Components.not_found :if={is_nil(@record)} />
      <div :if={@record}>
        <AshQuick.Components.details_header
          record={@record}
          scope={@scope}
          base_path={@base_path}
          params={@params}
          neighbours={@neighbours}
          featured={@options.details_featured_actions}
        />
        <AshQuick.Components.field_value record={@record} field={:status} scope={@scope} />
        <AshQuick.Components.action_button record={@record} action={:resolve} scope={@scope} />
        <AshQuick.Components.details_fields record={@record} scope={@scope} fields={@fields} />
      </div>

  `@record` is `nil` when the record is not there or the reader may not
  read it. `@fields` holds the page's `details: [fields: ...]` that the
  reader may see, and the record has them loaded. Load any other field
  with `details: [load: ...]`.

  ## Testing a details page

  Each row of the details page has a `data-field` attribute with the field's
  path, so a test can read one field's value without matching on its label.
  See the [Testing guide](testing.md).

  ## Lifecycle hooks

  A QuickView module can define these private functions:

    * `after_mount(socket, options)` — Runs after the default mount. Use it
      to add assigns.
    * `after_handle_params(socket, options)` — Runs after the params are
      handled. Use it to redirect or to add assigns for one action. A
      redirect from here wins over URL correction.
    * `prefill_form(socket, options)` — Returns the values a create form
      opens with. See "Values a create form opens with" below.
    * `adjust_form(state, options)` — See "Form state" below.

  For example:

      defmodule MyAppWeb.ProfileLive.Quick do
        use AshQuick.LiveView.QuickView,
          resource: MyApp.Settings.User

        defp after_handle_params(%{assigns: %{path: "/profile"}} = socket, _options) do
          socket |> push_patch(to: "/profile/\#{socket.assigns.current_user.id}")
        end

        defp after_handle_params(socket, _options), do: socket
      end

  ## Values a create form opens with

  `prefill_form(socket, options)` returns params for a create form, as a
  browser would post them. Keys can be atoms or strings. A list under a
  relationship argument that the action manages gives one sub-form row for
  each entry:

      defp prefill_form(%{assigns: %{copy_from: id}} = socket, _options)
           when is_binary(id) do
        scope = socket.assigns.scope
        order = MyApp.Sales.get_order!(id, load: [:lines], scope: scope)
        lines = Enum.map(order.lines, &%{product_id: &1.product_id, quantity: &1.quantity})

        %{customer_id: order.customer_id, lines: lines}
      end

      defp prefill_form(_socket, _options), do: %{}

  It runs once, when a create form opens, and not on the form's events.
  The person can remove the rows it gives and add more, as with any row.
  The form shows no errors until the person changes it. `adjust_form/2`
  sees the values.

  A change on the action can also fill a value when the form opens, under
  `AshQuick.form_build_stage/0`. That change sees the values of
  `prefill_form/2`. For a field that both set, `prefill_form/2` wins. A
  change cannot give sub-form rows: an argument it sets under the build
  stage draws no rows.

  The socket has the assigns the page has when the form opens. To open a
  create filled from a record, set an assign in your own event, then patch
  to the create:

      def handle_event("order_again", %{"id" => id}, socket) do
        socket = assign(socket, :copy_from, id)
        {:noreply, push_patch(socket, to: ~p"/orders/create")}
      end

      defp after_handle_params(socket, _options), do: assign(socket, :copy_from, nil)

  `after_handle_params/2` runs after the form is built. Clear the assign
  there, so the next create opens empty.

  ## Form state

  Use `adjust_form(state, options)` for a form that changes with what is
  typed into it, such as a field shown or required for one kind of record
  only. It takes an `AshQuick.FormState` and returns it changed:

      defmodule MyAppWeb.OrderLive.Quick do
        use AshQuick.LiveView.QuickView, resource: MyApp.Sales.Order

        alias AshQuick.FormState

        defp adjust_form(%{action: %{name: action}} = state, _options)
             when action in [:create, :update] do
          discount? = FormState.value(state, :kind) == :discount

          state
          |> FormState.hide(:discount_reason, not discount?)
          |> FormState.mark_required(:discount_reason, discount?)
        end

        defp adjust_form(state, _options), do: state
      end

  The state is built again from the form on every event, and the callback
  runs every time. So write the whole rule each time. It runs for a bulk
  action's form too. There `state.bulk?` is `true` and `state.record` is
  an empty record, so branch on `bulk?`.

    * A hidden field is not drawn.
    * A disabled field shows its value read-only.
    * A required field is drawn as required.

  The callback can only narrow what Ash allows. Each sub-form has its own
  state, and `AshQuick.FormState.update_each/3` reaches every row.
  `AshQuick.FormState.filter/3` narrows a picker's records, and
  `AshQuick.FormState.options/3` a fixed set of values. These decide what
  the input offers. A rule about which values may be saved belongs in the
  resource. See `AshQuick.FormState`.

  ## Sidebar

  A QuickView shows the navigation sidebar: the entries of `AshQuick.Nav`
  that the viewer can reach, in the groups the application declared. Turn it
  off with `sidebar: false`.

  A QuickView needs no nav declaration to appear there. It is found from its
  `quick_view/3` route, labelled with its resource's `plural_name` and given
  a default icon. Declare an `entry` to change that:

      defmodule MyAppWeb.Nav do
        use AshQuick.Nav

        nav do
          entry "/products", icon: "hero-cube-solid"
          entry "/profile", label: "My Profile", icon: {MyAppWeb.Icons, :profile}

          group "Catalog", ~w(/products /brands), icon: "hero-archive-box-solid"
        end
      end

  An icon is a heroicon class, a `{module, function}` that names a function
  component, or a function of one argument.

  ## What a resource needs

    * **The `AshQuick` extension.** A QuickView over a resource without it
      does not compile. Every resource the QuickView names needs it too,
      such as the destination of a relationship it shows or picks from.
    * **An `:id` that addresses one row.** It is used in URLs, for row
      selection and to fetch a record. It is the primary key, or covered by
      an `identity :unique_id, [:id]`.
    * **A lookup action**, on every resource a list reads or a picker
      searches. See "Lookup" in `AshQuick`.
    * **A display label.** See "Display" in `AshQuick`.

  Activation is optional. See "Activation" in `AshQuick`.

  ## Dependencies

  AshQuick needs `ash`, `ash_phoenix`, `phoenix` and `phoenix_live_view`. It
  also needs Tailwind CSS 4 with daisyUI 5: every component uses Tailwind
  and daisyUI classes (`btn`, `menu`, `modal`, `bg-base-100`), and they
  show unstyled without the daisyUI plugin. Each optional dependency turns
  a feature on. The [Production guide](production.md) lists them.
  """
  alias AshQuick.LiveView.QuickView
  alias AshQuick.LiveView.Liveness

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      use Phoenix.LiveView
      import Phoenix.Template, only: [embed_templates: 1]
      import AshQuick.LiveView.URLParams, only: [path_for_page: 3]
      alias AshQuick.LiveView.Utils
      alias AshQuick.LiveView.URLParams
      alias Phoenix.LiveView.JS
      @before_compile AshQuick.LiveView.QuickView

      embed_templates "action_*.html", suffix: "_html"

      @resource opts[:resource]
      @options AshQuick.LiveView.QuickView.Options.new(__MODULE__, @resource, opts)

      @doc """
      The options of this QuickView, as checked when it compiled.
      """
      def __ash_quick_options__, do: @options

      @impl true
      def mount(params, session, socket) do
        socket =
          socket
          |> assign(options: @options)
          |> QuickView.do_mount(params, session, @options)
          |> after_mount(@options)

        {:ok, socket}
      end

      defp after_mount(socket, _options), do: socket

      @impl true
      def handle_params(params, url, socket) do
        socket = Liveness.unsubscribe_all(socket, @options)

        if connected?(socket) do
          uri = URI.parse(url)
          # The assigns before this URL. An action opens over that page.
          previous = socket.assigns

          route = QuickView.route!(socket, uri)
          base_path = route.base_path

          {params, ash_action} = QuickView.resolve(params, @options, route)

          socket =
            socket
            |> assign(connected?: true)
            |> assign(:base_path, base_path)
            |> assign(:routed_shapes, route.served)
            |> assign(:path, uri.path)
            |> assign(:params, params)
            |> assign(:resource, @options.resource)
            |> assign(:ash_action, ash_action)

          # A URL naming an action this page cannot serve resolves to no action
          # and renders as not found.
          socket =
            if ash_action do
              socket
              |> QuickView.put_background(
                previous,
                uri,
                @options,
                &after_handle_params(&1, @options)
              )
              |> QuickView.do_handle_params(params, ash_action, @options)
              |> after_handle_params(@options)
            else
              QuickView.leave_page(socket)
            end

          socket = QuickView.canonicalize_query(socket, uri, base_path, ash_action)

          {:noreply, socket}
        else
          {:noreply, socket |> assign(connected?: false)}
        end
      end

      defp after_handle_params(socket, _options), do: socket

      @doc false
      def __ash_quick_adjust_form__(state, options), do: adjust_form(state, options)

      defp adjust_form(state, _options), do: state

      @doc false
      def __ash_quick_prefill_form__(socket, options), do: prefill_form(socket, options)

      defp prefill_form(_socket, _options), do: %{}

      defoverridable mount: 3
      defoverridable after_mount: 2
      defoverridable handle_params: 3
      defoverridable after_handle_params: 2
      defoverridable adjust_form: 2
      defoverridable prefill_form: 2
    end
  end

  defmacro __before_compile__(env) do
    env.module
    |> Module.get_attribute(:options)
    |> Liveness.verify_publishable!(env.module)

    if Module.defines?(env.module, {:render, 1}) do
      :ok
    else
      quote do
        @impl true
        def render(%{connected?: false} = var!(assigns)) do
          ~H"""
          <div class="flex flex-col h-full items-center justify-center p-8">
            <span class="loading loading-spinner loading-xl text-primary"></span>
          </div>
          """
        end

        def render(%{ash_action: nil} = assigns) do
          QuickView.render_unknown_action(assigns)
        end

        # The page under the modal is rendered from its snapshot, so typing in
        # the form never re-renders it. The form's render is assigned here,
        # because a template given `assigns` whole loses change tracking.
        def render(%{ash_quick_background: %{assigns: %{}}} = var!(assigns)) do
          var!(assigns) =
            assign(var!(assigns), :ash_quick_action, __ash_quick_render__(var!(assigns)))

          ~H"""
          <div inert>{__ash_quick_render__(@ash_quick_background.assigns)}</div>
          <AshQuick.LiveView.Components.ActionModal.action_modal
            class="w-11/12 max-w-5xl p-0"
            close={@ash_quick_background.path}
            flash={@flash}
          >
            {@ash_quick_action}
          </AshQuick.LiveView.Components.ActionModal.action_modal>
          """
        end

        # A bulk action opens over the list without leaving it, so the list
        # stays live and the selection stays.
        def render(assigns) do
          AshQuick.LiveView.Components.BulkActionView.with_page(
            assigns,
            __ash_quick_render__(assigns)
          )
        end

        @doc false
        # sobelow_skip ["DOS.StringToAtom"]
        def __ash_quick_render__(assigns) do
          assigns = AshQuick.LiveView.FormUploads.with_upload_names(assigns)
          template_function_name = "action_#{assigns.ash_action.name}_html" |> String.to_atom()

          if function_exported?(__MODULE__, template_function_name, 1) and
               not QuickView.forbidden_form?(assigns) do
            apply(__MODULE__, template_function_name, [assigns])
          else
            assigns
            |> QuickView.do_render(assigns.params, assigns.ash_action)
          end
        end
      end
    end
  end

  # The generated callbacks and a host's own `mount/3` or `handle_params/3` call
  # these.

  @doc """
  The base path of the route being served, as
  `AshQuick.LiveView.Router.quick_view/3` declared it.
  """
  defdelegate base_path!(socket, uri), to: QuickView.Address

  @doc """
  The route being served, as a map for `resolve/3`:

    * `:base_path` — its base path
    * `:shape` — which of the four routes of `AshQuick.LiveView.Router` it
      is
    * `:served` — the shapes its base path is served at
  """
  defdelegate route!(socket, uri), to: QuickView.Address

  @doc false
  defdelegate canonicalize_query(socket, uri, base_path, ash_action), to: QuickView.Address

  @doc false
  defdelegate correctable_query?(uri, canonical_path), to: QuickView.Address

  @doc """
  Renders the not-found page for a URL that names an action the resource
  does not have. A missing record gets the same page.
  """
  defdelegate render_unknown_action(assigns), to: QuickView.Render

  @doc """
  Whether to skip a custom `action_*` form template and show the built-in
  form view instead.

  The built-in form checks that the actor may run the action. A custom
  template has no such check of its own, so it is skipped when the actor may
  not run the action, or cannot read the record of an update. The built-in
  view then shows its "forbidden" panel.

  This applies to forms only. A custom template of a read action is always
  used.
  """
  defdelegate forbidden_form?(assigns), to: QuickView.Render

  @doc false
  defdelegate do_render(assigns, params, ash_action), to: QuickView.Render

  @doc false
  defdelegate leave_page(socket), to: QuickView.Page

  @doc false
  defdelegate do_mount(socket, params, session, options), to: QuickView.Page

  @doc false
  defdelegate do_handle_params(socket, params, ash_action, options), to: QuickView.Page

  @doc false
  defdelegate prepare_assigns(socket, ash_action, options), to: QuickView.Page

  @doc false
  defdelegate put_background(socket, previous, uri, options, after_handle_params),
    to: QuickView.Background

  @doc """
  What the page shows for a URL: the params and the action. `route` is the
  result of `route!/2`.

  The action is `nil` when the page cannot serve the URL, and the page then
  shows not found. That happens when the resource has no action of that
  name, or when the page's route is not served at its base path.
  """
  defdelegate resolve(url_params, options, route), to: QuickView.Resolve

  @doc false
  defdelegate action_from_params(params, options, shape), to: QuickView.Resolve
end
