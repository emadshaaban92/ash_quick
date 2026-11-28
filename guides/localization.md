# Localization

## Translating

`:gettext` names your Gettext backend, and AshQuick translates everything else
it draws there, in the `ash_quick` domain and in that backend's locale: its own
buttons, flashes and empty states, and the labels it draws. A label is English
wherever it comes from: a field or action name humanized, a `label:` option, a
`new_action_label`, a saved filter's label, a custom bulk item's title, a nav
entry or group, a page title, an enum's or a `one_of` atom's value. Many are
fixed when a QuickView compiles, so AshQuick translates each where it draws it,
on the process that renders, where the reader's locale is set. Set the locale
however you set it for your own pages, process-wide or on your backend.
Without `:gettext`, AshQuick draws English.

An export runs in a task of its own, which inherits no locale, so it is
written in the scope's (`AshQuick.Scope.locale/1`): the field
`use AshQuick.Scope, locale: :locale` names, or `config :ash_quick, locale:`
(`"en"`) when the scope names no field or it holds `nil`. Set the page's
locale from the scope, in the scope stage, and the two read alike:

```elixir
locale = AshQuick.Scope.locale(scope)
Gettext.put_locale(MyAppWeb.Gettext, locale)
```

## The label catalogue

Labels are not `gettext` call sites, so `mix gettext.extract` cannot find them.
`mix ash_quick.gen.gettext` writes `priv/gettext/ash_quick.pot` with AshQuick's
own messages and every label your nav and QuickViews draw, read off them along
with the resources they reach:

```bash
mix ash_quick.gen.gettext --locale ar
mix gettext.merge priv/gettext
```

`--locale ar` copies the Arabic translation AshQuick ships, as a starting point;
copied once, it is yours to edit. Run the task again when you add a field, an
action or a nav entry, and `mix ash_quick.gen.gettext --check` in CI fails
until you do. A label the task cannot read, such as the title of a bulk item a
function builds, is marked where you write it, and `mix gettext.extract` adds
it to the same template, which the task keeps:

```elixir
%{title: dgettext_noop("ash_quick", "Discount 10%"), func: JS.push("discount")}
```

## Rewording a label

A humanized name is only a default: `vat_number` reads "Vat Number", and a
locale code `ar` reads "Ar". Reword one where it is drawn, or in the catalogue:

* a `label` in the resource's `ash_quick` block, for a field, relationship,
  action, action argument or value, on every page that names it: list
  columns, details rows, form inputs, filters, row and bulk actions, error
  messages, and custom templates labelling it through `AshQuick.Labels`
  (`name/2`, `field/2`, `value/3`, given the resource). The task writes the
  declared label as the msgid, beside the humanized name, so a translator
  works from the English your readers see:

  ```elixir
  ash_quick do
    labels do
      label :vat_number, "VAT number"
      label :issue_bill_of_sale, "Issue Bill of Sale"
      label :status, :paid_off, "Paid off in full"
    end
  end
  ```

  A name or value the resource does not have does not compile;
* a `label:` on the QuickView's field, `{:vat_number, label: "VAT number"}`,
  for that page, over the resource's;
* a `label:` on an `Ash.Type.Enum`'s value (`ar: [label: "العربية"]`), for
  that value everywhere it shows, unless the resource labels it;
* a translation, for every page that draws the label, English included: give
  `"Vat Number"` a `msgstr` of `"VAT number"` in
  `priv/gettext/en/LC_MESSAGES/ash_quick.po`
  (`mix gettext.merge priv/gettext --locale en` creates it).

## Labels in context

One English label has one translation, wherever it is drawn, which is wrong
for a language whose words agree with the noun they describe: in Arabic a
cancelled loan is ملغى and a cancelled approval ملغاة. So a label of a
resource is looked up under that resource's context first, its short name for
a field, action or argument (`msgctxt "loan"`) and that and the field's name
for a value (`msgctxt "loan.status"`), and its context-free translation after.
Translate the context-free entry as usual, and add a contexted one only where
your language needs it:

```po
msgid "Cancelled"
msgstr "ملغاة"

msgctxt "loan.status"
msgid "Cancelled"
msgstr "ملغى"
```

`mix ash_quick.gen.gettext` keeps a contexted entry you add by hand: the
template lists each one some locale's `ash_quick.po` translates, so
`mix gettext.merge` does not delete it as obsolete (an entry whose label no
page draws under that context any more is left out, and does become
obsolete). `mix ash_quick.gen.gettext --contexts` writes every contexted
variant into the template, so a translator can see where each label is drawn;
leave the ones your language does not need empty. Two resources sharing a
short name share their contexts. Labels with no resource behind them, a nav
entry or a page title, have none.

A form's help text, from a `help` entry in the same `labels` section, is
translated like a label and listed by the same task (see "Help text" in the
`AshQuick` moduledoc).

## Missing translations

The template being complete does not make a locale's translation complete: an
entry left with an empty `msgstr` is drawn in English. To hear about those in
dev, override your backend's `handle_missing_translation/5`, which Gettext calls
for every message a locale has no translation for, AshQuick's included. A
label is reported once, under its context, and only when neither its
contexted nor its context-free entry is translated:

```elixir
# in MyAppWeb.Gettext, after `use Gettext.Backend`
require Logger

@impl Gettext.Backend
def handle_missing_translation(locale, domain, msgctxt, msgid, bindings) do
  # Once per process: a list names an enum value once, not once per row.
  key = {__MODULE__, :missing, locale, domain, msgctxt, msgid}

  # "en": the language the msgids are written in.
  if locale != "en" and !Process.get(key) do
    Process.put(key, true)
    Logger.warning("Missing #{locale} translation in #{domain}: #{inspect(msgid)}")
  end

  super(locale, domain, msgctxt, msgid, bindings)
end
```

Keep it to dev (the example app gates it on a `compile_env` flag).

AshQuick also emits `[:ash_quick, :translation, :missing]` for each of its own
messages and labels your backend has no translation for, with the locale,
context and msgid, so a handler or a test can hear about its gaps without the
override (see `AshQuick.Telemetry`).

## Labels in custom templates

A custom template that draws a resource's labels itself calls `AshQuick.Labels`
with the resource (`name/2` for a field, action or argument, `value/3` for a
value, `field/2` for a `:fields` entry, `translate/2` for an English string
and its `context/2`), so it reads the same as the pages around it.

## Ash's error messages

`:error_translator` is the function your forms translate errors with. AshQuick
puts Ash's error messages through it everywhere it shows one, in a flash as well
as next to an input. Ash marks its own messages for translation; to have them in
the catalogue a Phoenix `translate_error/1` reads, run:

```bash
mix ash.gen.gettext --domain errors
mix gettext.merge priv/gettext
```

A policy's `error_message` is a msgid too: add it to the same catalogue.

## Right-to-left pages

The page runs the way the locale writes: right to left for Arabic, Hebrew,
Persian and the other right-to-left scripts. AshQuick's markup uses logical
CSS properties, and its arrows and chevrons turn with the page, so `dir` on
`<html>` is the only switch. Set it, and `lang`, in your root layout:

```heex
<html lang={AshQuick.Locale.current()} dir={AshQuick.Locale.direction()}>
```

The dead render resolves the locale before a tab says who it is, so a tab that
turns out to be impersonating someone has the real user's `lang` and `dir`.
Push the right ones from the connected mount, and `attachAshQuick` (see the
[Installation guide](installation.md)) applies them to `<html>`:

```elixir
push_event(socket, "locale", %{
  lang: locale,
  dir: AshQuick.Locale.direction(locale)
})
```

## Dates, times and money

Dates, times and money are formatted with Localize, when it is loaded, in the
locale your Gettext backend translates in, and a `DateTime` is shown in the
reader's zone (see [Timezones](#timezones)). Without Localize, a date reads
`2026-10-25` and a timestamp `2026-10-25 17:37:27`. Localize ships English data
alone and downloads nothing unless told to: a locale it has no data for is
formatted in English, silently. So a host lists its locales and downloads their
data, the way it fetches its deps: in development, in CI, and in the build a
release is cut from.

1. List your locales in `config/config.exs`, the ones your Gettext backend
   has. `mix localize.download_locales` loads that file alone, before anything
   is compiled, so neither `runtime.exs` nor `Gettext.known_locales/1` works
   here:

   ```elixir
   config :localize, otp_app: :my_app, supported_locales: [:en, :ar]
   ```

   `otp_app:` puts the data under your app's `priv/localize`, so a release
   carries it.

2. Keep the data out of git; it is fetched, like your deps:

   ```gitignore
   /priv/localize/
   ```

3. Download it in development, next to `deps.get` in your `setup` alias:

   ```elixir
   setup: ["deps.get", "localize.download_locales", "ecto.setup", ...]
   ```

   A locale already downloaded at Localize's version is skipped, so running it
   again is cheap.

4. Download it in CI before the tests, and cache `priv/localize` on your lock
   file and config so a run fetches nothing new:

   ```yaml
   - uses: actions/cache@v6
     with:
       path: priv/localize
       key: localize-${{ hashFiles('mix.lock', 'config/config.exs') }}
   - run: mix localize.download_locales
   ```

5. Download it in the build a release is cut from, after `mix compile` and
   before `mix release`, beside `mix assets.deploy`:

   ```dockerfile
   RUN mix compile
   RUN mix localize.download_locales
   RUN mix assets.deploy
   RUN mix release
   ```

The data lands in every release. A locale's own data is small (`ar` is about
140 KB), but the task also downloads each locale's inflection data, which for
`ar` is about 11 MB. A host that would rather not ship it sets
`allow_runtime_locale_download: true` instead, and Localize fetches a locale
the first time a reader needs it, which needs the CDN reachable from
production.

Arabic (`ar`) is written in Latin digits (`460,000.00`); a locale of
`ar-u-nu-arab` writes Arabic-Indic ones (`٤٦٠٬٠٠٠٫٠٠`).

## Timezones

Lists, details pages, exports, print file names and the filter show a
timestamp in the zone of the reader's scope, `AshQuick.Scope.timezone/1`, and
`config :ash_quick, timezone:` when the scope names none. Which zone that is,
is yours to decide: one kept on the user, one for the whole organisation, or
the one the browser reports, which the LiveSocket can send beside the rest of
its params:

```javascript
params: () => ({
  _csrf_token: csrfToken,
  timezone: Intl.DateTimeFormat().resolvedOptions().timeZone
})
```

and the scope stage hands to the scope, which names the field
(`use AshQuick.Scope, timezone: :timezone`):

```elixir
timezone: Phoenix.LiveView.get_connect_params(socket)["timezone"]
```

A zone kept on the user is there on the first render as well; the browser's
arrives only once the socket connects. Any zone but UTC needs a full time zone
database, such as `tz`'s (`config :elixir, :time_zone_database,
Tz.TimeZoneDatabase`). A zone the database does not know reads as the
configured one, so a made-up one from a browser costs nothing. A page of your
own formats in the same zone by passing it:
`AshQuick.Config.format_datetime(value, AshQuick.Scope.timezone(scope))`.

`config :ash_quick, timezones:` says which zones a reader may have. Left
out, `:timezone` is the only one: every reader sees that zone, whatever their
scope names, which suits an application whose readers keep one clock. A list
(holding `:timezone`) allows those, and `:all` allows any zone the database
knows. A scope's zone outside them reads as `:timezone`, so a page never shows
a zone its forms will not take.

```elixir
config :ash_quick,
  timezone: "Europe/London",
  timezones: ["Europe/London", "Asia/Tokyo"]
```

A form's timestamp is typed into `AshQuick.Components.zoned_datetime_input/1`:
the time, and beside it the zone it is in, the reader's to begin with. With
one zone allowed there is nothing to pick, and no picker is drawn. A list is
offered in its own order. `:all` offers one zone per clock the world keeps
today, each named by its offset and the places that keep it (`(UTC+01:00)
Berlin, Paris, Madrid, …`), plus the reader's own: the server decides the
list, so every browser is offered the same. A hook composes the time and the
zone into the instant they mean and posts it under the field's own name, so
the action receives an ordinary timestamp. A custom form template, or a page
of your own, uses the same component:

```heex
<.zoned_datetime_input
  field={@form[:starts_at]}
  timezone={AshQuick.Scope.timezone(@scope)}
  label="Starts at"
/>
```

A plain `datetime-local` input reads its time as UTC, and shows the held value
in UTC.
