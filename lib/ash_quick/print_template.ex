defmodule AshQuick.PrintTemplate do
  @moduledoc """
  The behaviour of a PDF print template.

  A module that implements it is one print template for an Ash resource. It
  says what to load, and renders the records as a PDF through ChromicPDF.

  ## Example

  The simplest way is to return an HTML string. ChromicPDF renders it with
  `preferCSSPageSize: true`, so set the page size with `@page` CSS. Use
  `break-after: page` for a document with several pages.

      defmodule MyApp.PDF.ItemLabelTemplate do
        @behaviour AshQuick.PrintTemplate

        @impl true
        def label, do: "Item Labels"

        @impl true
        def load_opts, do: [:product, :seller]

        @impl true
        def render(records) do
          pages = Enum.map(records, &page_html/1) |> Enum.join("\\n")

          \"""
          <html>
          <head>
            <style>
              @page { margin: 0; size: A4; }
              .page { break-after: page; }
              .page:last-child { break-after: auto; }
            </style>
          </head>
          <body>\#{pages}</body>
          </html>
          \"""
        end

        defp page_html(record) do
          ~s(<div class="page"><h1>\#{escape(record.name)}</h1></div>)
        end

        defp escape(value) do
          value
          |> to_string()
          |> Phoenix.HTML.html_escape()
          |> Phoenix.HTML.safe_to_string()
        end
      end

  For a template that needs Chrome's own headers and footers, or other
  ChromicPDF options, return a `%{source: source, opts: opts}` map, or a
  list of them:

      defmodule MyApp.PDF.PickupListTemplate do
        @behaviour AshQuick.PrintTemplate

        @impl true
        def label, do: "Pickup List"

        @impl true
        def load_opts do
          [:customer, :assigned_to, transfers: [:product]]
        end

        @impl true
        def render(records) do
          Enum.map(records, fn record ->
            ChromicPDF.Template.source_and_options(
              content: "<h1>\#{escape(record.name)}</h1>",
              size: :a4,
              header: "<p>My Header</p>",
              header_height: "15mm"
            )
          end)
        end

        defp escape(value) do
          value
          |> to_string()
          |> Phoenix.HTML.html_escape()
          |> Phoenix.HTML.safe_to_string()
        end
      end

  ## Record data is untrusted

  A Chrome that runs on the server renders the HTML a template returns. So
  Chrome acts on any markup in a record:

    * A name of `<img src="http://10.0.0.5/admin">` makes the server
      request an internal address.
    * `<iframe src="file:///etc/passwd">` puts a file from the server's
      disk into the PDF the user downloads.

  Escaping is the protection. Pass every value from a record through
  `escape/1`, as the examples do, in headers and footers too. Its
  `to_string/1` lets it take a `Decimal`, a `Money`, a date or `nil` as
  well as a string. A template written as a HEEx function component escapes
  for you. Turn what it renders into a string with
  `Phoenix.HTML.Safe.to_iodata/1` and `IO.iodata_to_binary/1`.

  ### URLs from a record

  Escaping does not make a URL from a record safe. Chrome fetches whatever
  a `src`, a `<link>` `href` or a CSS `url()` names, escaped or not. That
  includes loopback, private addresses and `file://`.

    * Never put a URL from a record into one of them.
    * To show an image a record points at, read its bytes on the server
      (from `AshQuick.Storage`, for example) and inline them as a `data:`
      URI.
    * If a URL from a record must go in, accept it only when it starts
      with `data:image/`, and only as a quoted `<img>` `src` attribute
      (`src="..."`), where escaping works.
    * Keep it out of CSS. HTML escaping does not protect a CSS `url()`: a
      quote or a parenthesis in the value closes the URL and starts
      another.
    * Do not use it as an `<iframe>` or `<object>` source. There,
      `data:image/svg+xml` loads as a document, and Chrome fetches what
      that document refers to.

  ### ChromicPDF options

  ChromicPDF's own options limit what Chrome does. They do not replace
  escaping:

      children = [
        {ChromicPDF, offline: true, disable_scripts: true}
      ]

  `disable_scripts: true` stops scripts in the page. Use it when no
  template needs scripts. `offline: true` blocks frame navigations over
  http, such as an `<iframe>` to an internal address. Images, stylesheets
  and `file://` still load. So inline images and fonts as `data:` URIs in
  both cases. To keep Chrome from reaching anything at all, run it where
  the network and the disk hold nothing it should read, as ChromicPDF's
  "Security considerations" suggest.

  ## Printing from an action

  An action prints through a template with `AshQuick.Print`. The action's
  own button starts it. A print that only reads writes nothing, and
  `accept []` keeps its form from showing fields the action never writes:

      update :print_pickup_list do
        accept []
        manual fn changeset, _context -> {:ok, changeset.data} end
        change {AshQuick.Print, template: MyApp.PDF.PickupListTemplate, delivery: :download}
      end

  """

  @doc """
  The label of this template, such as "Pickup List". It is used in the file
  name.
  """
  @callback label() :: String.t()

  @doc """
  What the template needs loaded. It is passed to `Ash.Query.load/2` when
  the records are read.
  """
  @callback load_opts() :: keyword()

  @doc """
  Renders the records an action wrote. They are loaded with `load_opts/0`,
  and come in the order they were selected.

  It must return one of:

    * An HTML string. ChromicPDF renders it with `preferCSSPageSize: true`.
      Use `@page` CSS for the page size, and `break-after: page` for
      several pages. This is the simplest way, and the recommended one.
    * A `%{source: source, opts: opts}` map. It is passed to
      `ChromicPDF.print_to_pdf/2`. Use it when you need Chrome's own
      headers and footers, or other print options.
    * A list of `%{source: source, opts: opts}` maps. ChromicPDF renders
      each one by itself, which keeps its headers, footers and page
      numbers. MergePdf then joins the pages, without processing the fonts
      again.
  """
  @callback render(records :: [Ash.Resource.Record.t()]) ::
              String.t()
              | %{source: term(), opts: keyword()}
              | [%{source: term(), opts: keyword()}]
end
