# Forms

A create, an update or a destroy opens in a modal over the page it was opened
from, with a form AshQuick draws from the action: an input for each field it
accepts and each argument it takes. A QuickView's `form:` options pick the
fields and name widgets of the page's own (see
`AshQuick.LiveView.QuickView`), and a custom `action_<name>.html.heex`
template replaces the form for one action.

## Inputs

A field with a fixed set of values, an `Ash.Type.Enum` or an atom with
`one_of`, is picked from a select. A relationship is picked from its records,
searched through the destination's lookup action. Anything else gets an input
that follows its Ash type, through a NewType too:

- A date gets the browser's date picker, a time held to the second a time
  picker, and a naive datetime a `datetime-local` one. A time held to the
  microsecond stays text, since a time input carries milliseconds at most.
- A zoned timestamp gets its own input with a zone beside it (see the
  [Localization guide](localization.md)).
- An integer, float or decimal stays a text input, not `type="number"`, reads
  left to right in a right-to-left page, and brings up a phone's number pad
  (`inputmode`) when its `min` or `greater_than` rules out a negative value; a
  pad may have no minus key, so a field that allows one keeps the full
  keyboard. Arabic-Indic and Persian digits typed into it, with the Arabic
  decimal and thousands separators, are saved as the number they mean. A
  float or decimal also reads a decimal comma as a point: `12,5` is 12.5,
  while `1,000`, which could be a thousand, is left for Ash to refuse.
- A string gets `minlength` from `min_length` when Ash counts graphemes or
  code points, and no `maxlength`: a browser would cut a pasted value short
  without a word, and Ash's error under the input says when a value is too
  long.
- A `sensitive?` field gets a password input that never shows the stored
  value.

Each is a hint for the browser; Ash still casts and validates what is posted.

An AshMoney `Money` gets an amount box beside a currency select, which offers
the currencies `ex_money_opts: [only: ..., except: ...]` allows, and always
the one the field holds. With no `only` it offers every current currency but
the metals and units (some 165), so name the ones the field takes. See
`AshQuick.FormInput.Money`.

A type of your own can get an input of your own, in every form AshQuick draws,
sub-forms and bulk forms too:

```elixir
config :ash_quick,
  form_inputs: %{
    MyApp.Types.Phone => MyAppWeb.PhoneInput,
    {:array, MyApp.Types.Phone} => MyAppWeb.PhonesInput
  }
```

The module implements `AshQuick.FormInput`, which says which input wins when
several could draw a field.

Help text under an input comes only from a `help` entry in the resource's
`labels` section, never from a field's Ash `description` (see "Help text" in
the `AshQuick` moduledoc).

## Forms that could not save

A QuickView refuses to compile a form it could not save. A list of scalars
with no fixed set (`{:array, :atom}`, `{:array, :string}`, ...) gets one text
input, which posts a string the list refuses, so a page whose form, on any
public create, update or destroy, would offer one does not compile, and the
error lists every such field. Name its values, type its items with an
`Ash.Type.Enum`, give its type an input in `form_inputs`, render it with a form
widget that posts a list, or leave it out of the action:

```elixir
attribute :marks, {:array, :atom}, constraints: [items: [one_of: [:red, :green]]]

use AshQuick.LiveView.QuickView,
  resource: MyApp.Item,
  form: [widgets: %{tags: &__MODULE__.tags_input/1}]
```

Two form shapes are not supported, and compile all the same:

- A single embed inside another single embed gets no inputs: the outer
  embed's are drawn, the inner one's are not. Move the inner embed's
  attributes onto the outer one.
- An upload argument that the action's own change folds onto an embedded
  list the same form draws as sub-forms can't be saved: the file shows as a
  new row, and the save drops it. Leave that embed out of the action's
  `accept`, so the form draws only the upload.

## Picking related records

A list argument a `manage_relationship` change reads onto a many_to_many is
picked from that relationship's records, as tags. A list of ids posts each
record's primary key. A list of text posts names instead, when the change
looks them up by `value_is_key`, and its records are offered by that key:

```elixir
argument :labels, {:array, :string}

change manage_relationship(:labels,
         type: :append_and_remove,
         value_is_key: :name,
         on_no_match: :create
       )
```

When the change creates what matches nothing (`on_no_match: :create` or
`{:create, action}`), and that create accepts the key, the picker also offers
the typed text as a new value: its last row reads Add "Kayak", and what it
adds is a tag marked "new" until the form is saved. Ash then relates the
names that match and creates the rest. The row is offered only to an actor
`Ash.can?/3` lets run that create, asked as the create will run, without the
form's `action_source`. A list of ids never offers it, since a new value has
no id to post.

## Errors

A form shows a field error under its input. An error with no input to show it
(a field set by a change, or not accepted) is flashed with its field in front,
set off by a colon: `Ref: must match …`. Errors that name no field are flashed
as written. A custom form template is assumed to render an input for every
field the action offers; an error on a field it leaves out shows nowhere.

Every message goes through `:error_translator`, the function your forms
translate errors with, in a flash as well as next to an input (see the
[Localization guide](localization.md)). A run a policy refuses shows that
policy's `error_message` (see the [Authorization guide](authorization.md)).

## Actions too big for a modal

An action whose form is too big for a modal (many fields, a nested list,
several attachments) opens as a page of its own when its resource says so:

```elixir
ash_quick do
  forms do
    full_page [:register, :import]
  end
end
```

Cancel and a successful run return where the modal would, and a bulk run of
the action still opens in the modal over the list. See "Forms" in the
`AshQuick` moduledoc.

## Files an action produces

An action that makes a file of its own, a watermarked copy of an upload say,
hands it to the tab that ran it by marking the record it returns:

```elixir
Ash.Resource.put_metadata(record, :ash_quick_download, %{
  data: bytes,
  filename: "contract-watermarked.pdf",
  content_type: "application/pdf"
})
```

Run from a QuickView, each marked record's file is pushed over the LiveView
socket once the action has committed, and `attachAshQuick` saves it. Nothing
is stored and no link is handed out, so keep such files to a size that is
sensible to send that way. See `AshQuick.LiveView.DownloadUtils`.

A PDF printed from a template goes the same way: an action carrying
`change {AshQuick.Print, template: ..., delivery: :print | :download}` renders
an `AshQuick.PrintTemplate` after the action commits. See `AshQuick.Print`.
