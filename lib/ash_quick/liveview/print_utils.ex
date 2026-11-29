defmodule AshQuick.LiveView.PrintUtils do
  @moduledoc """
  Prints what an action wrote, when the action has the `AshQuick.Print`
  change. It renders the records with the configured `AshQuick.PdfRenderer`
  (ChromicPDF, unless the host names another) and pushes the PDF to the
  browser.

  It runs after the action has committed. So when the render fails, what
  the action wrote stays, and a flash says the PDF could not be produced.

  The PDF is sent over the LiveView socket as an `"ash_quick:pdf"` event.
  The listener of `attachAshQuick` (`assets/js/print.js`) saves or prints
  it. Nothing is stored and no link is created: only the tab that ran the
  action gets the PDF.
  """

  require Logger
  import Phoenix.LiveView, only: [push_event: 3, put_flash: 3]
  use Gettext, backend: AshQuick.Gettext

  @doc """
  Prints `result` when its records are marked for print. `result` is what
  an action returned: `{:ok, record}`, an `Ash.BulkResult`, or the result
  of `AshPhoenix.Form.submit/2`. For anything else, the socket is returned
  unchanged.
  """
  def print(socket, result) do
    case printed(result) do
      nil -> socket
      {print, records} -> deliver(socket, print, records)
    end
  end

  # A bulk run that wrote nothing prints nothing.
  defp printed({:ok, %_{} = record}), do: marked([record])
  defp printed(%Ash.BulkResult{status: :success, records: [_ | _] = records}), do: marked(records)
  defp printed(_not_written), do: nil

  # A change behind a `where:` marks only the records that passed, so only those
  # are printed, in order.
  defp marked(records) do
    case Enum.filter(records, &match?(%{__metadata__: %{ash_quick_print: _}}, &1)) do
      [] -> nil
      [%{__metadata__: %{ash_quick_print: print}} | _] = marked -> {print, marked}
    end
  end

  defp deliver(socket, print, records) do
    {filename, pdf} = timed_render!(print.template, records, socket.assigns.scope)

    push_event(socket, "ash_quick:pdf", %{data: pdf, filename: filename, delivery: print.delivery})
  rescue
    exception ->
      Logger.error(
        "printing #{inspect(print.template)} failed after its action was recorded\n" <>
          Exception.format(:error, exception, __STACKTRACE__)
      )

      put_flash(
        socket,
        :error,
        gettext("It was recorded, but its PDF could not be produced. Print it again.")
      )
  end

  # Timed as `[:ash_quick, :print]`.
  defp timed_render!(template, [%resource{} | _] = records, scope) do
    AshQuick.Telemetry.span(
      [:print],
      %{resource: resource, template: template, scope: scope, records: length(records)},
      fn -> {render!(template, records, scope), %{}} end
    )
  end

  defp render!(template, [%resource{} | _] = records, scope) do
    label = AshQuick.LiveView.Utils.label_fields(resource, AshQuick.Scope.tenant(scope))
    records = Ash.load!(records, label ++ template.load_opts(), scope: scope)

    {filename(template, resource, records, AshQuick.Scope.timezone(scope)),
     AshQuick.Config.pdf_renderer().render(template.render(records))}
  end

  # Dated in the reader's time zone.
  defp filename(template, resource, records, timezone) do
    label = template.label() |> String.downcase() |> String.replace(" ", "_")
    date = timezone |> AshQuick.Config.now_in_timezone() |> Calendar.strftime("%y-%m-%d-%H-%M-%S")

    name =
      case records do
        [record] ->
          "#{file_label(resource, record)}_#{label}"

        _ ->
          "#{Ash.Resource.Info.plural_name(resource)}_#{label}_#{length(records)}"
      end

    "#{name}-#{date}.pdf"
  end

  # A `sensitive?` label becomes a word in a filename, because some file systems
  # refuse asterisks.
  defp file_label(resource, record) do
    if AshQuick.Info.sensitive?(resource, AshQuick.Info.display_label(resource)),
      do: gettext("redacted"),
      else: AshQuick.Info.display_value(record) || record.id
  end
end
