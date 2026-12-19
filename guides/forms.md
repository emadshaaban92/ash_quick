# Forms

A create, an update or a destroy opens in a modal over the page you started
it from. AshQuick builds the form from the action: one input for each
attribute it accepts and each argument it takes.

You can change the form in two ways:

- A QuickView's `form:` options choose the fields and set custom widgets
  (see `AshQuick.LiveView.QuickView`).
- An `action_<name>.html.heex` template replaces the whole form for one
  action. It can draw the built-in fields in groups (see "Drawing a form
  yourself").

A QuickView's `prefill_form/2` gives a create form the values it opens
with (see "Values a create form opens with").

## Inputs

The input depends on the field:

- **A fixed set of values** (an `Ash.Type.Enum`, or an atom with `one_of`)
  gets a select.
- **A relationship** gets a picker that searches the related resource's
  lookup action.
- **A date or time** gets the browser's picker: a date picker, a time
  picker, or a `datetime-local` input for a naive datetime. A time with
  microsecond precision stays a text input.
- **A timestamp with a zone** gets its own input, with a timezone next to
  it (see the [Localization guide](localization.md)).
- **A number** gets a text input, not `type="number"`. On a phone it opens
  the number pad when `min` or `greater_than` rules out negative values.
  Arabic-Indic and Persian digits are saved as the number they mean. A
  float or decimal also reads a decimal comma: `12,5` is 12.5.
- **A string** gets `minlength` from `min_length`, when Ash counts graphemes
  or code points. It gets no `maxlength`: Ash's error under the input says
  when a value is too long.
- **A `sensitive?` field** gets a password input, which never shows the
  stored value. On an update, a blank one keeps the stored value. This
  holds in a sub-form's row too.

Inputs follow the Ash type through a NewType too. They are only hints for
the browser: Ash still casts and validates what the form sends.

### Money

An AshMoney `Money` gets an amount box next to a currency select. The
select offers the currencies that
`ex_money_opts: [only: ..., except: ...]` allows. With no `only`, that is
about 165 currencies, so name the ones your field takes. See
`AshQuick.FormInput.Money`.

### Your own inputs

You can give one of your own types its own input. It is used in every form
AshQuick draws, including sub-forms and bulk forms:

```elixir
config :ash_quick,
  form_inputs: %{
    MyApp.Types.Phone => MyAppWeb.PhoneInput,
    {:array, MyApp.Types.Phone} => MyAppWeb.PhonesInput
  }
```

The module implements `AshQuick.FormInput`. That moduledoc also says which
input is used when more than one could draw a field.

### A map drawn as several inputs

A widget or an input of your own can draw one `:map` field as several
inputs, one for each key:

```heex
<input name={@phx_field.name <> "[width]"} value={@phx_field.value["width"]} />
<input
  name={@phx_field.name <> "[height]"}
  value={@phx_field.value["height"]}
/>
```

While the person fills the form, the map your action gets holds more than
those keys. Each change event posts these beside them:

- `_unused_<key>`, from LiveView, for an input the person has not touched
  yet;
- `_used_<key>`, from AshQuick, for the input that changed.

A save posts neither. So after the person types in `width`, the map is
this when the form validates:

```elixir
%{
  "width" => "10",
  "height" => "",
  "_unused_height" => "",
  "_used_width" => "true"
}
```

And this when it saves:

```elixir
%{"width" => "10", "height" => ""}
```

AshQuick does not remove these keys. They tell a touched input from an
untouched one: `Phoenix.Component.used_input?/1` reads `_unused_<key>`, a
`_used_<key>` key counts as use, and
`AshQuick.LiveView.FieldErrors.for_field/1` relies on that. Ash casts a `:map`
whole, so a change or validation that checks the map's keys must skip them,
or the form shows an "unknown key" error while the person is still typing.
Code that calls the action can pass atom keys, such as `%{width: 10}`, so
check that a key is a string first:

```elixir
values =
  Map.reject(values, fn {key, _value} ->
    is_binary(key) and String.starts_with?(key, ["_unused_", "_used_"])
  end)
```

A map whose constraints name its `fields` keeps only those keys, so it
needs nothing.

### Help text

Help text under an input comes only from a `help` entry in the resource's
`labels` section. A field's Ash `description` is never shown. See "Help
text" in the `AshQuick` moduledoc.

## Forms that could not save

A QuickView does not compile if one of its forms could never save.

The usual case is a list of plain values with no fixed set, such as
`{:array, :atom}` or `{:array, :string}`. It would get one text input,
which sends a string, and the list type refuses a string. The compile error
lists every such field.

To fix it, do one of these:

- give the items a fixed set of values:

  ```elixir
  attribute :marks, {:array, :atom},
    constraints: [items: [one_of: [:red, :green]]]
  ```

- use an `Ash.Type.Enum` for the items;
- give the type an input in `form_inputs`;
- draw the field with a form widget that sends a list:

  ```elixir
  use AshQuick.LiveView.QuickView,
    resource: MyApp.Item,
    form: [widgets: %{tags: &__MODULE__.tags_input/1}]
  ```

- leave the field out of the action.

The same error comes for a form that edits stored records of a related
resource through a `manage_relationship` change, when a field of that
resource's primary key is not public. A row of such a form cannot send its
key, so it would be matched to its record by its place in the list. After a
row above it is removed, it would take the next record and save over it.
A single related record, such as a `has_one`, that cannot send its key is
replaced by a new record on save. The compile error names each
relationship.

To fix it, make every primary key field of the related resource public.
`uuid_primary_key` is public unless it says otherwise, so drop
`public?: false`:

```elixir
uuid_primary_key :id
```

A key made from the parent's id, such as `(order_id, line)` with a private
`order_id`, needs its own public `id` primary key, with an identity on the
old key. A form or a row that creates a new record is not checked, since
that record has no stored related records to edit. Neither is a form that
only adds related records, such as one with `type: :create`. Embeds are not
checked either.

### Not supported

Two form shapes compile but do not work:

- **A single embed inside another single embed.** The outer embed gets its
  inputs, and the inner one gets none. Move the inner embed's attributes
  onto the outer one.
- **An upload argument that the action's own change adds to an embedded
  list, when the same form shows that list as sub-forms.** The file shows
  as a new row, but the save drops it. Leave the embed out of the action's
  `accept`, so the form shows only the upload.

## Picking related records

Take a list argument that a `manage_relationship` change uses for a
many_to_many relationship. The form draws it as a tag picker over the
related records.

- A list of ids sends each picked record's primary key.
- A list of strings sends names instead, when the change finds records by
  `value_is_key`. The picker then offers the records by that key:

```elixir
argument :labels, {:array, :string}

change manage_relationship(:labels,
         type: :append_and_remove,
         value_is_key: :name,
         on_no_match: :create
       )
```

### Creating new values

When the change creates what it cannot find (`on_no_match: :create` or
`{:create, action}`) and that create accepts the key, the picker also
offers the text you typed as a new value. Its last row reads Add "Kayak".
Picking it adds a tag marked "new" until the form is saved. On save, Ash
relates the names that match and creates the rest.

The row is only offered to an actor that `Ash.can?/3` allows to run that
create. A list of ids never offers it, because a new value has no id to
send.

## Drawing a form yourself

An `action_create.html.heex` next to the QuickView module draws the create
form. `AshQuick.Components.form_fields/1` draws fields as the built-in
form does: pickers, sub-forms with Add and remove, help, errors and the
QuickView's widgets. Use it more than once to put content of your own
between the fields:

```heex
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
  />
  <:actions>
    <AshQuick.Components.cancel_button background={@ash_quick_background} />
  </:actions>
</AshQuick.Components.simple_form>
```

All the groups are one form, so the save takes the values of each.
`only` and `except` take field names as the form names them: `:brand` for
a `belongs_to`, not `:brand_id`. A name the action does not take raises.
The Cancel button goes back to the page under the modal.

## Values a create form opens with

A QuickView can give a create form its first values, sub-form rows
included. For example, "Order again" on an old order:

```elixir
def handle_event("order_again", %{"id" => id}, socket) do
  socket = assign(socket, :copy_from, id)
  {:noreply, push_patch(socket, to: ~p"/orders/create")}
end

defp prefill_form(%{assigns: %{copy_from: id}} = socket, _options)
     when is_binary(id) do
  scope = socket.assigns.scope
  order = MyApp.Sales.get_order!(id, load: [:lines], scope: scope)
  lines = Enum.map(order.lines, &Map.take(&1, [:product_id, :quantity]))

  %{customer_id: order.customer_id, lines: lines}
end

defp prefill_form(_socket, _options), do: %{}

defp after_handle_params(socket, _options), do: assign(socket, :copy_from, nil)
```

`prefill_form/2` runs once, when the form opens. The rows it gives can be
removed, and more added. The form shows no errors until the person changes
it. A change on the action that fills a value under
`AshQuick.form_build_stage/0` still runs. For a field that both set,
`prefill_form/2` wins. Only `prefill_form/2` can give sub-form rows. See
"Values a create form opens with" in `AshQuick.LiveView.QuickView`.

## Errors

A field error is shown under the field's input.

Some errors have no input to go under: the field is set by a change, or the
action does not accept it. Those are shown in a flash, with the field name
and a colon in front: `Ref: must match …`. An error that names no field is
shown in a flash as it is.

AshQuick assumes a custom form template has an input for every field the
action offers. An error on a field the template leaves out is not shown
anywhere.

Every message goes through `:error_translator`, in a flash as well as under
an input (see the [Localization guide](localization.md)). When a policy
refuses the action, the form shows that policy's `error_message` (see the
[Authorization guide](authorization.md)).

Your own `handle_event/3` that runs an action can show its error the same
way, with `AshQuick.error_message/2`:

```elixir
case Ash.update(changeset) do
  {:ok, _order} ->
    {:noreply, put_flash(socket, :info, "Order closed")}

  {:error, error} ->
    {:noreply, put_flash(socket, :error, AshQuick.error_message(error))}
end
```

## Actions too big for a modal

Some forms are too big for a modal: many fields, a nested list, several
attachments. The resource can make such an action open on a page of its
own:

```elixir
ash_quick do
  forms do
    full_page [:register, :import]
  end
end
```

Cancel and a successful save go back to where the modal would have. A bulk
run of the action still opens in the modal over the list. See "Forms" in
the `AshQuick` moduledoc.

## File downloads from an action

An action can make a file and send it to the browser tab that ran it, for
example a watermarked copy of an upload. Mark the record the action returns:

```elixir
Ash.Resource.put_metadata(record, :ash_quick_download, %{
  data: bytes,
  filename: "contract-watermarked.pdf",
  content_type: "application/pdf"
})
```

When the action runs from a QuickView, the file of each marked record is
sent over the LiveView socket after the action commits, and
`attachAshQuick` saves it. Nothing is stored and there is no link, so only
use this for files that are small enough to send over the socket. See
`AshQuick.LiveView.DownloadUtils`.

A PDF printed from a template works the same way. An action with
`change {AshQuick.Print, template: ..., delivery: :print | :download}`
renders an `AshQuick.PrintTemplate` after it commits. See `AshQuick.Print`.
