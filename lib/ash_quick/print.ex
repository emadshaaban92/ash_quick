defmodule AshQuick.Print do
  @moduledoc """
  A change that makes an action print. When the action runs from a
  QuickView (a row action, a bulk action, the details page or an action
  form), the records it wrote are rendered with a print template, and the
  PDF is sent to the browser.

      update :print do
        change {AshQuick.Print, template: MyApp.LetterTemplate, delivery: :print}
      end

  The PDF is rendered after the action has committed. So the action's
  transaction holds its locks only for its own writes. When the render
  fails, what the action wrote stays, and the page shows an error. AshQuick
  has no way to print again. The host gives one if it wants, for example an
  action that only prints, like the `accept []` example in
  `AshQuick.PrintTemplate`.

  A bulk run renders its records in one call to the template, in the order
  they were selected. With a `where:` on the change, only the records that
  pass it are printed.

  The change marks the records the action returns (`:ash_quick_print` in
  their metadata). Only a QuickView reads the mark. An action called from
  anywhere else, such as a seed or another action, just runs.

  Use it on a create or an update action, because those return the record
  to print. On a resource with the `AshQuick` extension, a print that could
  not work does not compile:

    * a print on a destroy action
    * a print with options the change does not accept
    * a print in an app with neither ChromicPDF nor its own `:pdf_renderer`
      (see `AshQuick.PdfRenderer`)

  Options:

    * `:template` — a module that implements `AshQuick.PrintTemplate`.
    * `:delivery` — `:download` (the default) saves the PDF. `:print` opens
      the browser's print dialog for it, and keeps no file.
  """
  use Ash.Resource.Change

  @deliveries [:download, :print]

  @impl true
  def init(opts) do
    case {Keyword.get(opts, :template), Keyword.get(opts, :delivery, :download)} do
      {template, delivery}
      when is_atom(template) and not is_nil(template) and delivery in @deliveries ->
        {:ok, [template: template, delivery: delivery]}

      _ ->
        {:error, "expected `template:` a module and `delivery:` one of #{inspect(@deliveries)}"}
    end
  end

  @impl true
  def change(changeset, opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, record ->
      {:ok, Ash.Resource.put_metadata(record, :ash_quick_print, Map.new(opts))}
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
