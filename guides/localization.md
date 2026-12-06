# Localization

## Translating

Set `:gettext` to your Gettext backend. AshQuick then translates everything
it draws through that backend, in the `ash_quick` domain and in the
backend's current locale. That covers its own buttons, flashes and empty
states, and every label. Without `:gettext`, AshQuick draws English.

A label always starts as English text, such as a humanized field name or
a `label:` option. AshQuick translates each label when it draws it, in the
process that renders the page. Set the locale there the same way you do for
your own pages.

### Exports

An export runs in its own task, and a task does not inherit the locale. So
an export uses the scope's locale, `AshQuick.Scope.locale/1`. That is the
field named in `use AshQuick.Scope, locale: :locale`. When the scope names
no field, or the field is `nil`, it is `config :ash_quick, locale:`
(`"en"` by default).

Set the page's locale from the scope too, in your scope step, so pages and
exports agree:

```elixir
locale = AshQuick.Scope.locale(scope)
Gettext.put_locale(MyAppWeb.Gettext, locale)
```

## The label catalogue

Labels are not `gettext` calls in your code, so `mix gettext.extract`
cannot find them. `mix ash_quick.gen.gettext` writes
`priv/gettext/ash_quick.pot` for you. It holds AshQuick's own messages and
every label your nav and QuickViews draw, including labels from the
resources they use:

```bash
mix ash_quick.gen.gettext --locale ar
mix gettext.merge priv/gettext
```

- `--locale ar` copies the Arabic translation that comes with AshQuick, as
  a starting point. After that the file is yours to edit.
- Run the task again when you add a field, an action or a nav entry.
- In CI, `mix ash_quick.gen.gettext --check` fails when the template is out
  of date.

The task cannot read some labels, such as the title of a bulk item that a
function builds. Mark those in your code. `mix gettext.extract` adds them
to the same template, and the task keeps them:

```elixir
%{title: dgettext_noop("ash_quick", "Discount 10%"), func: JS.push("discount")}
```

## Rewording a label

A humanized name is only a default. `vat_number` becomes "Vat Number", and
a locale code `ar` becomes "Ar". There are four ways to reword a label.

**In the resource**, with a `label` in its `ash_quick` block. This works
for a field, a relationship, an action, an action argument or a value:

```elixir
ash_quick do
  labels do
    label :vat_number, "VAT number"
    label :issue_bill_of_sale, "Issue Bill of Sale"
    label :status, :paid_off, "Paid off in full"
  end
end
```

The label is used on every page that names the thing: list columns,
details rows, form inputs, filters, row and bulk actions, and error
messages. Custom templates get it through `AshQuick.Labels`. The gettext
task writes your label as the msgid, so translators work from the English
your users see. A name or value the resource does not have is a compile
error.

**In the QuickView**, with a `label:` on the field:
`{:vat_number, label: "VAT number"}`. This is for that page only, and it
wins over the resource's label.

**On an `Ash.Type.Enum` value**, with a `label:`
(`ar: [label: "العربية"]`). This is used everywhere the value is shown,
unless the resource labels it.

**In a translation**, English included. Give `"Vat Number"` a `msgstr` of
`"VAT number"` in `priv/gettext/en/LC_MESSAGES/ash_quick.po`
(`mix gettext.merge priv/gettext --locale en` creates that file). This
applies to every page that draws the label.

## Labels in context

By default one English label has one translation, wherever it is shown.
That is wrong for a language where a word changes with the noun it
describes. In Arabic, a cancelled loan is ملغى and a cancelled approval is
ملغاة.

So AshQuick looks up a resource's label with a context first, and without
one after that:

- For a field, an action or an argument, the context is the resource's
  short name: `msgctxt "loan"`.
- For a value, it is the short name and the field's name:
  `msgctxt "loan.status"`.

Translate the entry without a context as usual. Add an entry with a context
only where your language needs it:

```po
msgid "Cancelled"
msgstr "ملغاة"

msgctxt "loan.status"
msgid "Cancelled"
msgstr "ملغى"
```

`mix ash_quick.gen.gettext` keeps an entry with a context that you add by
hand, so `mix gettext.merge` does not remove it as obsolete.
`mix ash_quick.gen.gettext --contexts` writes every context variant to the
template, so a translator can see where each label is used. Leave the ones
your language does not need empty.

Two resources with the same short name share their contexts. A label with
no resource behind it, such as a nav entry or a page title, has no context.

A form's help text comes from a `help` entry in the same `labels` section.
It is translated like a label and listed by the same task. See "Help text"
in the `AshQuick` moduledoc.

## Missing translations

A complete template does not mean a complete translation. An entry with an
empty `msgstr` is shown in English.

To log those in development, override `handle_missing_translation/5` in
your backend. Gettext calls it for every message with no translation in the
current locale, including AshQuick's. A label is reported once, with its
context, and only when both its entries (with and without the context) are
untranslated:

```elixir
# in MyAppWeb.Gettext, after `use Gettext.Backend`
require Logger

@impl Gettext.Backend
def handle_missing_translation(locale, domain, msgctxt, msgid, bindings) do
  key = {__MODULE__, :missing, locale, domain, msgctxt, msgid}

  # Skip "en", the language of the msgids, and log each message once per
  # process.
  if locale != "en" and !Process.get(key) do
    Process.put(key, true)
    Logger.warning("Missing #{locale} translation in #{domain}: #{inspect(msgid)}")
  end

  super(locale, domain, msgctxt, msgid, bindings)
end
```

Only do this in development. The example app turns it on with a
`compile_env` flag.

AshQuick also emits a `[:ash_quick, :translation, :missing]` telemetry
event for each of its own messages and labels that has no translation. The
event carries the locale, the context and the msgid, so a handler or a test
can find the gaps without the override. See `AshQuick.Telemetry`.

## Labels in custom templates

A custom template that draws a resource's labels should call
`AshQuick.Labels` with the resource, so it matches the pages around it:

- `name/2` for a field, an action or an argument;
- `value/3` for a value;
- `field/2` for a `:fields` entry;
- `translate/2` for an English string, with `context/2` for its context.

## Ash's error messages

Set `:error_translator` to the function your forms translate errors with.
AshQuick passes every Ash error message through it, in a flash as well as
under an input.

Ash marks its own messages for translation. To add them to the catalogue
that a Phoenix `translate_error/1` reads, run:

```bash
mix ash.gen.gettext --domain errors
mix gettext.merge priv/gettext
```

A policy's `error_message` is a msgid too. Add it to the same catalogue.

## Right-to-left pages

A page follows the direction of its locale: right to left for Arabic,
Hebrew, Persian and the other right-to-left scripts. AshQuick's markup uses
logical CSS properties, and its arrows and chevrons flip with the page. So
all you set is `dir` on `<html>`. Set it, and `lang`, in your root layout:

```heex
<html lang={AshQuick.Locale.current()} dir={AshQuick.Locale.direction()}>
```

`AshQuick.Locale.direction/1` gives the direction of any locale:

```elixir
iex> AshQuick.Locale.direction("ar")
"rtl"
iex> AshQuick.Locale.direction("en")
"ltr"
```

There is one special case. The first render happens before the tab has said
who it is. If the tab is impersonating someone, that render has the real
user's `lang` and `dir`. Push the right values once the socket connects,
and `attachAshQuick` (see the [Installation guide](installation.md)) sets
them on `<html>`:

```elixir
push_event(socket, "locale", %{
  lang: locale,
  dir: AshQuick.Locale.direction(locale)
})
```

## Dates, times and money

When Localize is loaded, dates, times and money are formatted with it, in
the locale of your Gettext backend. A `DateTime` is shown in the reader's
timezone (see [Timezones](#timezones)). Without Localize, a date looks like
`2026-10-25` and a timestamp like `2026-10-25 17:37:27`.

Localize only comes with English data, and it downloads nothing unless you
tell it to. A locale with no data is formatted in English, with no warning.
So list your locales and download their data in development, in CI and in
your release build:

1. List your locales in `config/config.exs`. Use the ones your Gettext
   backend has. `mix localize.download_locales` reads only that file,
   before anything is compiled, so `runtime.exs` and
   `Gettext.known_locales/1` do not work here:

   ```elixir
   config :localize, otp_app: :my_app, supported_locales: [:en, :ar]
   ```

   `otp_app:` puts the data under your app's `priv/localize`, so a release
   includes it.

2. Keep the data out of git. It is downloaded, like your deps:

   ```gitignore
   /priv/localize/
   ```

3. Download it in development, after `deps.get` in your `setup` alias:

   ```elixir
   setup: ["deps.get", "localize.download_locales", "ecto.setup", ...]
   ```

   A locale that is already downloaded for the current Localize version is
   skipped, so running it again is cheap.

4. Download it in CI before the tests. Cache `priv/localize`, keyed on your
   lock file and config, so most runs download nothing:

   ```yaml
   - uses: actions/cache@v6
     with:
       path: priv/localize
       key: localize-${{ hashFiles('mix.lock', 'config/config.exs') }}
   - run: mix localize.download_locales
   ```

5. Download it in the release build, after `mix compile` and before
   `mix release`:

   ```dockerfile
   RUN mix compile
   RUN mix localize.download_locales
   RUN mix assets.deploy
   RUN mix release
   ```

The data is part of every release. For `ar` it is about 11 MB, most of it
inflection data. If you do not want to ship that, set
`allow_runtime_locale_download: true`. Localize then downloads a locale the
first time a reader needs it, so production must be able to reach the CDN.

Arabic (`ar`) uses Latin digits (`460,000.00`). The locale `ar-u-nu-arab`
uses Arabic-Indic digits (`٤٦٠٬٠٠٠٫٠٠`).

## Timezones

Lists, details pages, exports, print file names and the filter show a
timestamp in the timezone of the reader's scope,
`AshQuick.Scope.timezone/1`. When the scope has none, they use
`config :ash_quick, timezone:`.

### Where the timezone comes from

That is your choice. It can be a field on the user, one zone for the whole
organisation, or the zone the browser reports. For the browser's zone, send
it with the LiveSocket's params:

```javascript
params: () => ({
  _csrf_token: csrfToken,
  timezone: Intl.DateTimeFormat().resolvedOptions().timeZone
})
```

Then pass it to the scope in your scope step. The scope names the field
with `use AshQuick.Scope, timezone: :timezone`:

```elixir
timezone: Phoenix.LiveView.get_connect_params(socket)["timezone"]
```

Things to know:

- A zone kept on the user is there on the first render. The browser's zone
  arrives only when the socket connects.
- Any zone other than UTC needs a full timezone database, such as `tz`:
  `config :elixir, :time_zone_database, Tz.TimeZoneDatabase`.
- A zone the database does not know is replaced by the configured one, so a
  made-up zone from a browser does no harm.
- To format a timestamp in the same zone on your own pages, pass the zone:
  `AshQuick.Config.format_datetime(value, AshQuick.Scope.timezone(scope))`.

### Which timezones are allowed

`config :ash_quick, timezones:` says which zones a reader may have:

- **Not set**: `:timezone` is the only zone. Every reader sees that zone,
  whatever their scope says. This fits an app whose users all share one
  clock.
- **A list** (which must include `:timezone`): those zones are allowed.
- **`:all`**: any zone the database knows is allowed.

A scope zone outside the allowed ones is replaced by `:timezone`. So a page
never shows a zone that its forms would not accept.

```elixir
config :ash_quick,
  timezone: "Europe/London",
  timezones: ["Europe/London", "Asia/Tokyo"]
```

### Timestamp inputs

A form's timestamp uses `AshQuick.Components.zoned_datetime_input/1`: a time
input with a timezone select next to it. The select starts at the reader's
zone.

- With one zone allowed, there is no select.
- With a list, the select offers the zones in the list's order.
- With `:all`, it offers one zone for each clock in use in the world today,
  such as `(UTC+01:00) Berlin, Paris, Madrid, …`, plus the reader's own.

The action gets a normal timestamp: a hook joins the time and the zone
before the form is sent.

Use the same component in a custom form template or on your own pages:

```heex
<AshQuick.Components.zoned_datetime_input
  field={@form[:starts_at]}
  timezone={AshQuick.Scope.timezone(@scope)}
  label="Starts at"
/>
```

A plain `datetime-local` input, in contrast, reads and shows its time in
UTC.
