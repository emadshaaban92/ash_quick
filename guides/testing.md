# Testing

## Asserting on a details page

Each row on a QuickView details page has a `data-field` attribute with the
field's path:

- `:licence_holder_name` is `data-field="licence_holder_name"`;
- `[vehicle: :chassis_number]` is `data-field="vehicle.chassis_number"`. A
  relationship path joins its parts with `.`.

The name comes from the path, not from the label. Rewording or translating
a label does not change it. So a test can check one field's value with a
plain selector:

```elixir
assert_has(session, ~s([data-field="licence_holder_name"] dd),
  text: value,
  exact: true
)

assert_has(session, ~s([data-field="vehicle.chassis_number"] dd),
  text: vin,
  exact: true
)
```

Always put the name in quotes in the selector. A `.`, and the `?` or `!` at
the end of many Ash attribute names (`active?`), are not valid in an
unquoted CSS identifier.

A few more things to know:

- PhoenixTest compares the visible text. A value with `'` or `&` matches as
  you read it, not as it is escaped in the HTML.
- `exact: true` makes the assertion match that value only.
- A page can list a field twice, so the attribute is not an `id`.
- A custom details template can put the same attribute on its own rows
  with `AshQuick.LiveView.QuickField.data_field/1`:

  ```elixir
  iex> AshQuick.LiveView.QuickField.data_field(vehicle: :chassis_number)
  "vehicle.chassis_number"
  ```

## Testing a print

A test suite usually has no Chrome to render a PDF. Set your own renderer
with `config :ash_quick, pdf_renderer:`. If it returns the template's HTML,
a test can read what the print says from the pushed event. See
`AshQuick.PdfRenderer`.

## Translations

`mix ash_quick.gen.gettext --check` fails when the label catalogue is out
of date. The `[:ash_quick, :translation, :missing]` telemetry event lets a
test catch a label that a locale has not translated. See the
[Localization guide](localization.md).

## The whole app

`mix ash_quick.check --strict` fails on any defect across the resources,
the router, the nav and the access control. See the
[Production guide](production.md).
