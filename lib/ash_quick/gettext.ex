defmodule AshQuick.Gettext do
  @moduledoc """
  The Gettext backend that marks AshQuick's own strings for translation,
  and passes them to the host's Gettext backend to be translated.

  Modules that draw text `use Gettext, backend: AshQuick.Gettext` and call
  `gettext/1`. Labels go through `AshQuick.Labels`. The domain defaults to
  `ash_quick`, so the calls never name it.

  This backend has no translations. `priv/gettext/ash_quick.pot` is only
  the template that `mix gettext.extract` writes from the calls. So every
  lookup misses here, and is then looked up in the backend that
  `config :ash_quick, gettext:` names, in the same domain and in that
  backend's locale. A host translates AshQuick in its own
  `priv/gettext/<locale>/LC_MESSAGES/ash_quick.po`, merged from the
  template `mix ash_quick.gen.gettext` writes. With no backend configured,
  everything is drawn in English.

  A message that the host's backend cannot translate either is emitted as
  `[:ash_quick, :translation, :missing]` (see `AshQuick.Telemetry`). This
  happens after the backend's own `handle_missing_translation/5` has
  returned. So a host can log or test for the gaps in its `ash_quick.po`
  without overriding that function.

  ## Translating

  From this repository:

      mix gettext.extract

  This rewrites `priv/gettext/ash_quick.pot` from the `gettext/1` calls.
  A locale that this package gives hosts as a starting point is in
  `priv/gettext_seeds/<locale>/LC_MESSAGES/ash_quick.po`. To add new
  messages to it:

      mix gettext.merge priv/gettext_seeds/ar/LC_MESSAGES/ash_quick.po priv/gettext/ash_quick.pot

  `test/gettext_catalogue_test.exs` fails while a seed is missing a message,
  has an empty one in any plural form, or still has one marked fuzzy.
  `gettext.merge` marks a message fuzzy when it guesses it from an old one.
  """
  use Gettext.Backend,
    otp_app: :ash_quick,
    priv: "priv/gettext",
    default_domain: "ash_quick"

  # Asks the host's backend in its own locale. `:default` means it has no
  # translation either, which is emitted as `[:ash_quick, :translation,
  # :missing]`.
  @impl Gettext.Backend
  def handle_missing_translation(locale, domain, msgctxt, msgid, bindings) do
    case AshQuick.Config.gettext() do
      nil ->
        super(locale, domain, msgctxt, msgid, bindings)

      host ->
        host_locale = Gettext.get_locale(host)

        host_locale
        |> host.lgettext(domain, msgctxt, msgid, bindings)
        |> missed(host, host_locale, domain, msgctxt, msgid, nil)
    end
  end

  @impl Gettext.Backend
  def handle_missing_plural_translation(locale, domain, msgctxt, msgid, plural, n, bindings) do
    case AshQuick.Config.gettext() do
      nil ->
        super(locale, domain, msgctxt, msgid, plural, n, bindings)

      host ->
        host_locale = Gettext.get_locale(host)
        bindings = Map.put(bindings, :count, n)

        host_locale
        |> host.lngettext(domain, msgctxt, msgid, plural, n, bindings)
        |> missed(host, host_locale, domain, msgctxt, msgid, plural)
    end
  end

  @doc false
  # Emits `[:ash_quick, :translation, :missing]` when the answer is `:default`
  # and returns the answer unchanged. `AshQuick.Labels` uses it too.
  def missed(answer, backend, locale, domain, msgctxt, msgid, msgid_plural) do
    if elem(answer, 0) == :default do
      AshQuick.Telemetry.event([:translation, :missing], %{
        backend: backend,
        locale: locale,
        domain: domain,
        msgctxt: msgctxt,
        msgid: msgid,
        msgid_plural: msgid_plural
      })
    end

    answer
  end
end
