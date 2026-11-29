defmodule Mix.Tasks.AshQuick.Gen.Gettext do
  @shortdoc "Writes the Gettext template for AshQuick's strings and labels"

  @moduledoc """
  Writes `ash_quick.pot` into the `priv` directory of the Gettext backend
  that `config :ash_quick, gettext:` names. The template lists every string
  AshQuick shows: its own text, and the labels of this application's pages.

      mix ash_quick.gen.gettext
      mix ash_quick.gen.gettext --locale ar
      mix ash_quick.gen.gettext --check

  `mix gettext.extract` cannot find labels and help text, because they are
  not `gettext` calls. This task reads them from the nav, the QuickViews its
  router serves and the resources those reach:

    * field, action and value names, or the labels a resource declares for
      them
    * `label:` options, nav entries and page titles
    * the help text of a resource's `help` entries

  The task cannot read a label that code builds, such as the title of a
  bulk item a function returns. Mark such a label where you write it, with
  `dgettext_noop("ash_quick", "…")`. `mix gettext.extract` then adds it to
  the same template, and this task keeps it.

  Run the two tasks in any order. This one sorts messages by the project's
  `gettext: [sort_by_msgid: ...]`, as `gettext.extract` does. Then merge the
  template into each locale as usual:

      mix gettext.merge priv/gettext

  ## Options

    * `--locale` / `-l` — also copies the translation AshQuick ships for
      that locale, when the backend has no
      `<locale>/LC_MESSAGES/ash_quick.po` yet. AshQuick ships Arabic (`ar`).
      `gettext.merge` then adds the labels to it. For any other locale,
      create the file with `mix gettext.merge priv/gettext --locale <locale>`.

    * `--contexts` — also writes each label of a resource under that
      resource's context: `msgctxt "loan"` for a field or an action, and
      `"loan.status"` for a value of `:status` (see
      `AshQuick.Labels.context/2`). A label is looked up with its context
      first and without it second. So translate only the entries your
      language needs and leave the rest empty. Pass it to `--check` too.
      Without it, the template still lists each entry with a context that
      some locale's `ash_quick.po` translates, so such a translation is not
      lost in `gettext.merge`.

    * `--check` — writes nothing, and fails when the template on disk
      differs from the one the task would write. That happens when a field,
      an action or a nav entry was added and the template was not written
      again. Use it in CI, next to `mix gettext.extract --check-up-to-date`.

  The labels come from the router as compiled in the current environment. A
  router that serves test-only pages in `test` lists their labels too. So
  run this task and `--check` in the same environment, the one the pages
  ship in.
  """

  use Mix.Task

  alias AshQuick.Gettext.Template

  # The nav, the router and the resources are read by introspection, as
  # `mix ash_quick.check` reads them: compiled and configured, not started.
  @requirements ["app.config"]

  @impl Mix.Task
  def run(argv) do
    {opts, _rest} =
      OptionParser.parse!(argv,
        strict: [locale: :string, check: :boolean, contexts: :boolean],
        aliases: [l: :locale]
      )

    priv = priv()
    path = Path.join(priv, "ash_quick.pot")
    existing = if File.exists?(path), do: Expo.PO.parse_file!(path)

    template =
      AshQuick.Config.nav()
      |> Template.build(existing,
        sort_by_msgid: sort_by_msgid(),
        contexts: opts[:contexts],
        translated: Template.translated(priv)
      )
      |> Expo.PO.compose()
      |> IO.iodata_to_binary()

    if opts[:check] do
      check(path, template)
    else
      File.mkdir_p!(priv)
      File.write!(path, template)
      Mix.shell().info([:green, "* writing ", :reset, path])

      if locale = opts[:locale], do: seed(priv, locale)

      Mix.shell().info("\nNow run: mix gettext.merge #{priv}")
    end
  end

  defp priv do
    case AshQuick.Config.gettext() do
      nil ->
        Mix.raise("""
        mix ash_quick.gen.gettext writes into the priv of the Gettext backend AshQuick
        translates through, and none is configured:

            config :ash_quick, gettext: MyAppWeb.Gettext
        """)

      backend ->
        backend.__gettext__(:priv)
    end
  end

  # Read as `mix gettext.extract` reads it, so the two write the same order.
  defp sort_by_msgid do
    case Mix.Project.config()[:gettext][:sort_by_msgid] do
      true -> :case_sensitive
      sort -> sort
    end
  end

  defp check(path, template) do
    if File.read(path) != {:ok, template} do
      Mix.raise("#{path} is out of date; run `mix ash_quick.gen.gettext`")
    end
  end

  defp seed(priv, locale) do
    target = Path.join([priv, locale, "LC_MESSAGES", "ash_quick.po"])

    case {Template.seed(locale), File.exists?(target)} do
      {_seed, true} ->
        Mix.shell().info("#{target} already exists; leaving it as it is")

      {nil, false} ->
        Mix.shell().info(
          "AshQuick ships no #{locale} translation; " <>
            "`mix gettext.merge #{priv} --locale #{locale}` creates an empty one"
        )

      {seed, false} ->
        File.mkdir_p!(Path.dirname(target))
        File.cp!(seed, target)
        Mix.shell().info([:green, "* copying ", :reset, target])
    end
  end
end
