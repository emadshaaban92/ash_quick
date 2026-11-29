defmodule AshQuick.PdfRenderer do
  @moduledoc """
  The behaviour that turns what a print template's `render/1` returned into
  the PDF a print delivers. The PDF is returned base64-encoded, as it is
  sent over the socket.

  `config :ash_quick, pdf_renderer: MyApp.PdfRenderer` replaces the default,
  `AshQuick.PdfRenderer.ChromicPDF`. This is useful in a test suite with no
  Chrome: a renderer that returns the template's HTML lets a test read it
  from the pushed event.

  A renderer raises when it cannot render. The action has already been
  saved by then, and the page says its PDF could not be produced.
  """

  @doc "Renders a print template's output to a PDF, base64-encoded."
  @callback render(
              String.t()
              | %{source: term(), opts: keyword()}
              | [%{source: term(), opts: keyword()}]
            ) :: String.t()
end
