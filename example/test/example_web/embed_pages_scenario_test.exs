defmodule ExampleWeb.EmbedPagesScenarioTest do
  @moduledoc """
  An embed on the pages of a QuickView that names no field: the list, the
  details page and the export draw it by its public attributes, and a
  `sensitive?` attribute inside it reaches none of them, nor the form.

  Over `Example.Test.EmbedPages`, which holds one embed, a list of embeds
  with no primary key (one holding an embed of its own) and a list of embeds
  with one. Each has a `sensitive?` pin.
  """
  use ExampleWeb.FeatureCase, async: true

  import Phoenix.LiveViewTest,
    only: [
      live: 2,
      render: 1,
      element: 2,
      element: 3,
      form: 2,
      form: 3,
      has_element?: 2,
      render_click: 1,
      render_change: 2,
      render_submit: 1,
      render_async: 2
    ]

  alias Example.Test.{EmbedPages, S3Stub}

  @modal "#ash-quick-action-modal"
  @form "#{@modal} form[phx-submit=save]"
  @export_timeout to_timeout(second: 5)

  # Not hex digits alone: a page and a CSV hold random UUIDs, which can hold
  # any short run of them.
  @secrets ~w(pin-zq-contact pin-zq-line token-zq-maker pin-zq-seat)

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  defp record(attrs \\ []) do
    EmbedPages
    |> Ash.Changeset.for_create(
      :create,
      Map.merge(
        %{
          code: unique("EP"),
          contact: %{name: "Mona", pin: "pin-zq-contact", born_on: ~D[1990-01-02]},
          lines: [
            %{name: "First", pin: "pin-zq-line", maker: %{name: "Acme", token: "token-zq-maker"}}
          ],
          seats: [%{name: "A1", pin: "pin-zq-seat"}]
        },
        Map.new(attrs)
      )
    )
    |> Ash.create!(authorize?: false)
  end

  defp stored(record), do: Ash.get!(EmbedPages, record.id, authorize?: false)

  defp refute_secrets(html) do
    for secret <- @secrets, do: refute(html =~ secret)
    # `Contact.note` is not public.
    refute html =~ "internal"
    html
  end

  describe "a page that names no field" do
    test "the list draws each embed on one line", %{conn: conn} do
      record = record()

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages?search=#{record.code}")
      refute_secrets(render(view))

      assert cell(view, "Contact") ==
               "born_on: Jan 2, 1990 · name: Mona · pin: ********Redacted"

      assert cell(view, "Lines") == "1 item"
      assert cell(view, "Seats") == "1 item"
    end

    test "the list draws an embed that is not set as an empty cell", %{conn: conn} do
      record = record(contact: nil, lines: [], seats: [])

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages?search=#{record.code}")

      assert cell(view, "Contact") == ""
      assert cell(view, "Lines") == ""
    end

    test "the details page draws each embed as a tree", %{conn: conn} do
      record = record()

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}")
      refute_secrets(render(view))

      assert tree(view, "contact") == "born_on:Jan 2, 1990name:Monapin:********Redacted"

      # The embed inside a line is a branch of its own.
      assert tree(view, "lines") =~
               "maker:2 keysname:Acmetoken:********Redactedname:Firstpin:********Redacted"

      assert tree(view, "seats") =~ "name:A1pin:********Redacted"
    end

    test "the export holds each embed as JSON, its pin masked", %{conn: conn, admin: admin} do
      record = record()

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages?search=#{record.code}")

      view |> element("a", "CSV") |> render_click()
      render_async(view, @export_timeout)

      csv = admin |> exported_csv() |> refute_secrets()

      assert csv =~
               ~s("{""born_on"":""1990-01-02"",""name"":""Mona"",""pin"":""**redacted**""}")

      assert csv =~
               ~s("[{""maker"":{""name"":""Acme"",""token"":""**redacted**""},) <>
                 ~s(""name"":""First"",""pin"":""**redacted**""}]")
    end
  end

  describe "the update form" do
    test "holds no stored pin, whatever is done on it", %{conn: conn} do
      record = record()

      {:ok, view, html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")
      refute_secrets(html)

      for name <- ~w(form[contact][pin] form[lines][0][pin] form[lines][0][maker][token]
                     form[seats][0][pin]) do
        assert has_element?(view, ~s|#{@form} input[type=password][name="#{name}"]:not([value])|)
      end

      view |> change(%{"code" => unique("EP")}, "code") |> refute_secrets()

      view
      |> element("#{@form} [phx-click='add-form'][phx-value-path='form[lines]']")
      |> render_click()
      |> refute_secrets()

      # Sealed and opened again, the rows are drawn from the record.
      view |> change(%{"sealed" => "true"}, "sealed") |> refute_secrets()
      view |> change(%{"sealed" => "false"}, "sealed") |> refute_secrets()
    end

    test "draws back a pin that was typed into it", %{conn: conn} do
      record = record()

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")
      change(view, %{"lines" => %{"0" => %{"pin" => "typed-zq"}}}, "lines")

      assert has_element?(view, ~s(#{@form} input[name="form[lines][0][pin]"][value="typed-zq"]))
      refute_secrets(render(view))
    end

    test "a save with every pin left blank keeps them all", %{conn: conn} do
      record = record()

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")

      view
      |> form(@form, %{"form" => %{"lines" => %{"0" => %{"name" => "Renamed"}}}})
      |> render_submit()

      assert %{
               contact: %{name: "Mona", pin: "pin-zq-contact"},
               lines: [
                 %{name: "Renamed", pin: "pin-zq-line", maker: %{token: "token-zq-maker"}}
               ],
               seats: [%{name: "A1", pin: "pin-zq-seat"}]
             } = stored(record)
    end

    test "a pin typed into one row replaces only that one", %{conn: conn} do
      record = record()

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")

      view
      |> form(@form, %{"form" => %{"seats" => %{"0" => %{"pin" => "typed-zq"}}}})
      |> render_submit()

      assert %{
               contact: %{pin: "pin-zq-contact"},
               lines: [%{pin: "pin-zq-line", maker: %{token: "token-zq-maker"}}],
               seats: [%{pin: "typed-zq"}]
             } = stored(record)
    end

    test "a row added beside a stored one keeps the stored one's pin", %{conn: conn} do
      record = record()

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")

      view
      |> element("#{@form} [phx-click='add-form'][phx-value-path='form[lines]']")
      |> render_click()

      view
      |> form(@form, %{"form" => %{"lines" => %{"1" => %{"name" => "Second", "pin" => "new-zq"}}}})
      |> render_submit()

      assert [%{name: "First", pin: "pin-zq-line"}, %{name: "Second", pin: "new-zq"}] =
               stored(record).lines
    end

    test "a row removed above a stored one leaves that one its own pin", %{conn: conn} do
      record =
        record(
          lines: [%{name: "First", pin: "pin-zq-line"}, %{name: "Second", pin: "pin-zq-second"}]
        )

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")

      view
      |> element("#{@form} [phx-click='remove-form'][phx-value-path='form[lines][0]']")
      |> render_click()
      |> refute_secrets()

      refute render(view) =~ "pin-zq-second"
      view |> form(@form) |> render_submit()

      assert [%{name: "Second", pin: "pin-zq-second"}] = stored(record).lines
    end

    test "a save on a record with no contact keeps its lists", %{conn: conn} do
      record =
        EmbedPages
        |> Ash.Changeset.for_create(:create, %{
          code: unique("EP"),
          lines: [%{name: "First"}],
          seats: [%{name: "A1"}]
        })
        |> Ash.create!(authorize?: false)

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")
      assert has_element?(view, ~s|#{@form} input[name="form[lines][0][name]"]|)
      assert has_element?(view, ~s|#{@form} input[name="form[seats][0][name]"]|)

      view |> form(@form, %{"form" => %{"code" => record.code <> "x"}}) |> render_submit()

      assert %{lines: [%{name: "First"}], seats: [%{name: "A1"}]} =
               Ash.get!(EmbedPages, record.id, authorize?: false)
    end

    test "a save on a record with no contact keeps its tags", %{conn: conn} do
      tag =
        EmbedPages.Tag
        |> Ash.Changeset.for_create(:create, %{name: unique("T")})
        |> Ash.create!(authorize?: false)

      record =
        EmbedPages
        |> Ash.Changeset.for_create(:create, %{code: unique("EP")})
        |> Ash.create!(authorize?: false)

      EmbedPages.Tagging
      |> Ash.Changeset.for_create(:create, %{record_id: record.id, tag_id: tag.id})
      |> Ash.create!(authorize?: false)

      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")
      view |> form(@form, %{"form" => %{"code" => record.code <> "x"}}) |> render_submit()

      assert [%{id: tag_id}] =
               Ash.get!(EmbedPages, record.id, authorize?: false, load: :tags).tags

      assert tag_id == tag.id
    end

    test "a create saves the pins typed into its rows", %{conn: conn} do
      code = unique("EP")
      {:ok, view, _html} = live(conn, ~p"/test/embed_pages/create")

      view
      |> element("#{@form} [phx-click='add-form'][phx-value-path='form[lines]']")
      |> render_click()

      view
      |> form(@form, %{
        "form" => %{"code" => code, "lines" => %{"0" => %{"name" => "New", "pin" => "new-zq"}}}
      })
      |> render_submit()

      assert [%{lines: [%{name: "New", pin: "new-zq"}]}] =
               Ash.read!(EmbedPages, authorize?: false) |> Enum.filter(&(&1.code == code))
    end

    test "draws a sealed record's embeds read-only, each pin masked", %{conn: conn} do
      record = record(sealed: true)

      {:ok, view, html} = live(conn, ~p"/test/embed_pages/#{record.id}/update")
      refute_secrets(html)

      refute has_element?(view, "#{@form} [name^='form[contact]']")
      refute has_element?(view, "#{@form} [name^='form[lines]']")

      assert disabled(view, "contact") =~
               "born_on: Jan 2, 1990 · name: Mona · pin: ********Redacted"

      assert disabled(view, "lines") =~
               "maker: {name: Acme, token: ********Redacted} · name: First · pin: ********Redacted"

      assert disabled(view, "seats") =~ "name: A1 · pin: ********Redacted"

      view |> form(@form) |> render_submit()

      assert %{contact: %{pin: "pin-zq-contact"}, lines: [%{pin: "pin-zq-line"}]} = stored(record)
    end
  end

  # A change to one input, posted with what the rest of the page holds.
  defp change(view, params, target) do
    view
    |> form(@form)
    |> render_change(%{"form" => params, "_target" => ["form", target]})
  end

  # The text of the one row's cell in the column headed `header`.
  defp cell(view, header) do
    doc = view |> render() |> LazyHTML.from_fragment()
    headers = doc |> LazyHTML.query("thead th") |> Enum.map(&String.trim(LazyHTML.text(&1)))
    index = Enum.find_index(headers, &(&1 == header))

    [row] = doc |> LazyHTML.query("tbody tr") |> Enum.to_list()
    row |> LazyHTML.query("td") |> Enum.at(index) |> text()
  end

  # The text of the tree the details page draws for `field`, without its Raw
  # JSON.
  defp tree(view, field) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s([data-field="#{field}"] [data-stored-map="details"] > ul))
    |> text()
  end

  defp disabled(view, field) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s(#{@form} [data-disabled-field="#{field}"]))
    |> text()
  end

  defp text(node), do: node |> LazyHTML.text() |> String.replace(~r/\s+/, " ") |> String.trim()

  defp exported_csv(actor) do
    key = "exports/#{actor.id}/"

    assert body =
             Enum.find_value(1..40, fn _attempt ->
               case Enum.find(S3Stub.keys(), &String.contains?(&1, key)) do
                 nil ->
                   Process.sleep(25)
                   nil

                 key ->
                   S3Stub.body(key)
               end
             end),
           "no export was written under #{key}"

    body
  end
end
