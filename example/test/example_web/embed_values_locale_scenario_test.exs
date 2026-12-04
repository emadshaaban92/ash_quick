defmodule ExampleWeb.EmbedValuesLocaleScenarioTest do
  @moduledoc """
  A value inside an embed reads as the same value does at the top level: in
  the reader's locale and, for a timestamp, in the reader's zone. On the list
  and on the details page.

  Over `Example.Test.EmbedPages`, whose `deal` embed holds a money, a
  decimal, a date and a timestamp, whose `terms` embed holds an integer, a
  float, a time and a naive datetime, and whose record holds the same values
  at the top level. The reader is Arabic and in Tokyo. An Egyptian pound
  reads `ج.م.` in Arabic, which needs the data
  `mix localize.download_locales` fetches.
  """
  use ExampleWeb.FeatureCase, async: true

  import Phoenix.LiveViewTest, only: [live: 2, render: 1]

  alias Example.Test.EmbedPages

  @values %{
    price: Money.new(:EGP, "460000"),
    rate: Decimal.new("12345.678"),
    due_on: ~D[2026-03-04],
    signed_at: ~U[2026-11-12 18:14:15Z]
  }

  @terms %{
    count: 12_345,
    ratio: 9876.5,
    opens_at: ~T[09:30:15],
    logged_at: ~N[2026-03-04 05:06:07]
  }

  setup %{conn: conn, admin: admin} do
    assert File.exists?(Application.app_dir(:example, "priv/localize/locales/ar.etf")),
           "no Arabic Localize data; run `mix localize.download_locales`"

    arabic = Ash.update!(admin, %{locale: :ar}, actor: admin)

    deal = Ash.Seed.seed!(EmbedPages.Deal, @values)
    terms = Ash.Seed.seed!(EmbedPages.Terms, @terms)
    extra = Ash.Seed.seed!(EmbedPages.Extra, %{meta: %{"year" => 2026}, n: 12_345})

    record =
      Ash.Seed.seed!(
        EmbedPages,
        @values
        |> Map.merge(@terms)
        |> Map.merge(%{code: unique("EV"), deal: deal, terms: terms, extra: extra})
      )

    {:ok, conn: conn |> log_in(arabic) |> in_timezone("Asia/Tokyo"), record: record}
  end

  for {embed, fields} <- [
        deal: [:price, :rate, :due_on, :signed_at],
        terms: [:count, :ratio, :opens_at, :logged_at]
      ],
      field <- fields do
    @embed embed
    @field field

    test "the list draws #{field} inside an embed as it draws it at the top level", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/test/embed_pages?search=#{ctx.record.code}")
      doc = view |> render() |> LazyHTML.from_fragment()

      top = cell(doc, @field)
      assert top != ""
      assert pairs(cell(doc, @embed))[Atom.to_string(@field)] == top
    end

    test "the details page draws #{field} inside an embed as it draws it at the top level",
         ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/test/embed_pages/#{ctx.record.id}")
      doc = view |> render() |> LazyHTML.from_fragment()

      top = doc |> LazyHTML.query(~s([data-field="#{@field}"] dd)) |> text()
      assert top != ""

      inside =
        doc
        |> LazyHTML.query(
          ~s([data-field="#{@embed}"] [data-stored-map="details"] li[data-key="#{@field}"])
        )
        |> text()

      assert String.trim_leading(inside, "#{@field}:") |> String.trim() == top
    end
  end

  # A `:map` attribute has no declared types, so a number in it may be an id
  # or a year, which grouping would misread as `2,026`.
  test "a number in an embed's map reads as stored, beside a grouped integer", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/test/embed_pages?search=#{ctx.record.code}")
    doc = view |> render() |> LazyHTML.from_fragment()

    assert pairs(cell(doc, :extra)) == %{"meta" => "{year: 2026}", "n" => cell(doc, :count)}

    {:ok, view, _html} = live(ctx.conn, ~p"/test/embed_pages/#{ctx.record.id}")

    assert view
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query(
             ~s([data-field="extra"] [data-stored-map="details"] li[data-key="year"])
           )
           |> text() == "year:2026"
  end

  test "the money inside an embed reads in Arabic", ctx do
    {:ok, view, _html} = live(ctx.conn, ~p"/test/embed_pages?search=#{ctx.record.code}")
    doc = view |> render() |> LazyHTML.from_fragment()

    assert cell(doc, :deal) =~ "ج.م."
    refute cell(doc, :deal) =~ "EGP"
  end

  # The text of the one row's cell for `field`. The list's columns follow the
  # resource's attributes, so the cell is found by its header's position.
  defp cell(doc, field) do
    label =
      field |> Atom.to_string() |> String.split("_") |> Enum.map_join(" ", &String.capitalize/1)

    headers = doc |> LazyHTML.query("thead th") |> Enum.map(&text/1)

    index =
      Enum.find_index(headers, &(&1 == label)) || flunk("no column #{label}: #{inspect(headers)}")

    [row] = doc |> LazyHTML.query("tbody tr") |> Enum.to_list()
    row |> LazyHTML.query("td") |> Enum.at(index) |> text()
  end

  # A stored-map cell's `key: value` pairs, keyed by name.
  defp pairs(cell) do
    cell
    |> String.split(" · ")
    |> Map.new(fn pair ->
      [key, value] = String.split(pair, ": ", parts: 2)
      {key, value}
    end)
  end

  defp text(node), do: node |> LazyHTML.text() |> String.replace(~r/\s+/, " ") |> String.trim()
end
