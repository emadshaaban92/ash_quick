defmodule ExampleWeb.NeighboursScenarioTest do
  @moduledoc """
  A details page's previous and next arrows, and the counter between them:
  stepping through the list the visitor came from.

  Over `/products` for the most part. `Example.Test.NeighbourRows` at
  `/test/neighbour_rows` is the list that cannot be counted, and
  `Example.Test.NeighbourQueueLive.Quick` at `/test/neighbour_queue` is a host's
  own details page, with a Done button that moves on through
  `AshQuick.LiveView.Neighbours`.

  The list's reads are counted through its telemetry event, kept to this
  test's own visitor, since a `:telemetry` handler hears every process.
  """
  use ExampleWeb.FeatureCase, async: true

  alias Example.Test.NeighbourRows

  @read [:ash_quick, :list, :read, :stop]

  setup_all do
    for n <- 1..5 do
      NeighbourRows
      |> Ash.Changeset.for_create(:create, %{code: "Neighbour row #{n}"})
      |> Ash.create!(authorize?: false)
    end

    :ok
  end

  setup %{admin: admin} do
    %{brand: brand(actor: admin), category: category(actor: admin)}
  end

  defp products(ctx, names, opts \\ []) do
    for name <- names do
      product([name: name, brand: ctx.brand, category: ctx.category, actor: ctx.admin] ++ opts)
    end
  end

  defp numbered(prefix, range), do: Enum.map(range, &"#{prefix} #{pad(&1)}")
  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(2, "0")

  # Counts the list reads made for `user` from here on.
  defp count_reads(user) do
    id = {__MODULE__, make_ref()}
    :telemetry.attach(id, @read, &__MODULE__.forward_read/4, {self(), user.id})
    on_exit(fn -> :telemetry.detach(id) end)
  end

  @doc false
  def forward_read(_event, _measurements, %{scope: scope, page_number: page}, {pid, user_id}) do
    if match?(%{current_user: %{id: ^user_id}}, scope), do: send(pid, {:list_read, page})
  end

  defp reads do
    receive do
      {:list_read, page} -> [page | reads()]
    after
      0 -> []
    end
  end

  defp open_row(view, record) do
    view |> element(~s(tr[id="#{record.id}"] a), "View details") |> render_click()
    assert_patch(view)
  end

  defp go(view, direction) do
    view |> element(~s([data-neighbour="#{direction}"])) |> render_click()
    assert_patch(view)
  end

  defp title(view), do: view |> element("h1") |> render() |> text()
  defp counter(view), do: view |> element("[data-neighbours-position]") |> render() |> text()

  defp text(html),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  defp disabled?(view, direction),
    do: has_element?(view, ~s(button[data-neighbour="#{direction}"][disabled]))

  defp encode_filter(rows) do
    %{"operator" => "and", "children" => rows}
    |> JSON.encode!()
    |> :base64.encode()
    |> URI.encode_www_form()
  end

  defp row(field, operator, value),
    do: %{"field_name" => field, "operator" => operator, "value" => value}

  defp saved_filter(owner, name, rows) do
    Ash.Seed.seed!(Example.Accounts.SavedFilter, %{
      name: name,
      filter: rows |> encode_filter() |> URI.decode_www_form(),
      resource: "Example.Catalog.Product",
      owner_id: owner.id
    })
  end

  describe "from a list" do
    test "next and previous step through the rows without reading the list again", ctx do
      %{conn: conn, admin: admin} = ctx
      [one, two, three, _four] = products(ctx, numbered("Lamp", 1..4))
      products(ctx, ["Tent"])

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products?search=Lamp")
      count_reads(admin)

      assert open_row(view, one) == ~p"/products/#{one.id}?search=Lamp"
      assert title(view) == one.name
      assert counter(view) == "1 of 4"

      assert go(view, "next") == ~p"/products/#{two.id}?search=Lamp"
      assert title(view) == two.name
      assert counter(view) == "2 of 4"

      assert go(view, "next") == ~p"/products/#{three.id}?search=Lamp"
      assert title(view) == three.name
      assert counter(view) == "3 of 4"

      assert go(view, "previous") == ~p"/products/#{two.id}?search=Lamp"
      assert title(view) == two.name
      assert counter(view) == "2 of 4"

      # The page of rows the list read is still held: no arrow read it again.
      assert reads() == []
    end

    test "the arrows are drawn disabled at the two ends of the list", ctx do
      %{conn: conn, admin: admin} = ctx
      [first, last] = products(ctx, numbered("Lamp", 1..2))

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products")

      open_row(view, first)
      assert disabled?(view, "previous")
      refute disabled?(view, "next")

      go(view, "next")
      assert title(view) == last.name
      assert disabled?(view, "next")
      refute disabled?(view, "previous")
    end

    test "next follows a search", ctx do
      %{conn: conn, admin: admin} = ctx
      [lamp_1, _tent, lamp_2] = products(ctx, ["A Lamp", "B Tent", "C Lamp"])

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products?search=Lamp")
      open_row(view, lamp_1)

      assert go(view, "next") == ~p"/products/#{lamp_2.id}?search=Lamp"
      assert counter(view) == "2 of 2"
      assert disabled?(view, "next")
    end

    test "next follows a named filter", ctx do
      %{conn: conn, admin: admin} = ctx
      [sale_1] = products(ctx, ["A Lamp"], tags: [:sale])
      products(ctx, ["B Lamp"])
      [sale_2] = products(ctx, ["C Lamp"], tags: [:clearance])

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products?selected_filters=on_sale")
      open_row(view, sale_1)

      assert go(view, "next") == ~p"/products/#{sale_2.id}?selected_filters=on_sale"
      assert counter(view) == "2 of 2"
      assert disabled?(view, "next")
    end

    test "next follows a custom filter", ctx do
      %{conn: conn, admin: admin} = ctx
      [lamp_1, _tent, lamp_2] = products(ctx, ["A Lamp", "B Tent", "C Lamp"])

      filter =
        encode_filter([%{"field_name" => "name", "operator" => "contains", "value" => "Lamp"}])

      {:ok, view, _html} = conn |> log_in(admin) |> live("/products?custom_filter=#{filter}")
      open_row(view, lamp_1)

      path = go(view, "next")
      assert %URI{path: details, query: "custom_filter=" <> _} = URI.parse(path)
      assert details == ~p"/products/#{lamp_2.id}"
      assert counter(view) == "2 of 2"
      assert disabled?(view, "next")
    end

    test "next follows a sort", ctx do
      %{conn: conn, admin: admin} = ctx
      [one, two, three] = products(ctx, numbered("Lamp", 1..3))

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products?sort=-name")
      open_row(view, three)
      assert counter(view) == "1 of 3"

      assert go(view, "next") == ~p"/products/#{two.id}?sort=-name"
      assert go(view, "next") == ~p"/products/#{one.id}?sort=-name"
      assert counter(view) == "3 of 3"
      assert disabled?(view, "next")
    end
  end

  describe "at the edge of a page" do
    test "the arrows cross to the page before and after, and Back to list follows", ctx do
      %{conn: conn, admin: admin} = ctx
      all = products(ctx, numbered("Lamp", 1..45))
      [twentieth, twenty_first] = Enum.slice(all, 19, 2)

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products")
      count_reads(admin)

      assert open_row(view, twentieth) == ~p"/products/#{twentieth.id}"
      assert counter(view) == "20 of 45"

      assert go(view, "next") == ~p"/products/#{twenty_first.id}?page=2"
      assert title(view) == twenty_first.name
      assert counter(view) == "21 of 45"
      # One read, of the second page.
      assert reads() == [2]

      assert has_element?(view, ~s(a[aria-label="Back to list"][href="/products?page=2"]))

      assert go(view, "previous") == ~p"/products/#{twentieth.id}"
      assert title(view) == twentieth.name
      assert counter(view) == "20 of 45"
      assert reads() == [1]

      go(view, "next")
      view |> element(~s(a[aria-label="Back to list"])) |> render_click()
      assert assert_patch(view) == ~p"/products?page=2"
      assert has_element?(view, "td", twenty_first.name)
      refute has_element?(view, "td", twentieth.name)
    end

    test "the last record of the last page has no next", ctx do
      %{conn: conn, admin: admin} = ctx
      all = products(ctx, numbered("Lamp", 1..22))

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products?page=2")
      open_row(view, List.last(all))

      assert counter(view) == "22 of 22"
      assert disabled?(view, "next")
      refute disabled?(view, "previous")
    end

    # The rows after the page were deleted while the details page was open.
    test "an arrow that finds no page to cross to is drawn disabled", ctx do
      %{conn: conn, admin: admin} = ctx
      all = products(ctx, numbered("Lamp", 1..21))
      [twentieth, twenty_first] = Enum.slice(all, 19, 2)

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products")
      open_row(view, twentieth)
      Ash.destroy!(twenty_first, actor: admin)

      view |> element(~s([data-neighbour="next"])) |> render_click()

      assert title(view) == twentieth.name
      assert disabled?(view, "next")
    end
  end

  describe "opened with no list before it" do
    test "shows neither arrows nor counter, and reads no list", ctx do
      %{conn: conn, admin: admin} = ctx
      [_one, two, _three] = products(ctx, numbered("Lamp", 1..3))
      count_reads(admin)

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/products/#{two.id}?search=Lamp")
      # A read started beside the page would be waited for here, however long
      # it took, so the checks below cannot pass by running before its answer.
      render_async(view)

      assert title(view) == two.name
      refute has_element?(view, "[data-neighbours]")
      assert has_element?(view, ~s(a[aria-label="Back to list"][href="/products?search=Lamp"]))
      assert reads() == []
    end
  end

  describe "a list that cannot be counted" do
    test "draws the arrows alone, and ends where the list does", %{conn: conn, admin: admin} do
      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/test/neighbour_rows")

      view |> element("tbody tr:first-child a", "View details") |> render_click()
      assert_patch(view)
      assert title(view) == "Neighbour row 1"
      assert has_element?(view, "[data-neighbours]")
      refute has_element?(view, "[data-neighbours-position]")
      assert disabled?(view, "previous")

      # Rows 2 and 4 end their pages. Row 5 ends the list.
      for n <- 2..5 do
        go(view, "next")
        assert title(view) == "Neighbour row #{n}"
        refute has_element?(view, "[data-neighbours-position]")
      end

      assert disabled?(view, "next")
      assert go(view, "previous") =~ "?page=2"
      assert title(view) == "Neighbour row 4"
    end
  end

  describe "a host's own details page" do
    test "places the arrows and the counter", ctx do
      %{conn: conn, admin: admin} = ctx
      [one, two] = products(ctx, numbered("Lamp", 1..2))

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/test/neighbour_queue")
      open_row(view, one)

      assert has_element?(view, "#queue-arrows [data-neighbours-position]", "1 of 2")
      assert go(view, "next") == ~p"/test/neighbour_queue/#{two.id}"
      assert title(view) == two.name
    end

    test "moves on from its own event, by the kept page and then by a fresh read", ctx do
      %{conn: conn, admin: admin} = ctx
      [one] = products(ctx, ["Lamp 01"])
      [two] = products(ctx, ["Lamp 02"], tags: [:staff_pick])
      [three, four] = products(ctx, ["Lamp 03", "Lamp 04"])

      {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/test/neighbour_queue?limit=3")
      open_row(view, one)
      count_reads(admin)

      # Done takes the first product out of the list's filter. It keeps its
      # place in the kept page, so the next row is found from there, past the
      # one the predicate skips.
      view |> element("button", "Done") |> render_click()
      assert assert_patch(view) == ~p"/test/neighbour_queue/#{three.id}?limit=3"
      assert title(view) == three.name
      assert counter(view) == "3 of 4"
      assert reads() == []

      # The kept page has no row after the third. The page is read again, and
      # now holds the second and fourth products.
      view |> element("button", "Done") |> render_click()
      assert assert_patch(view) == ~p"/test/neighbour_queue/#{four.id}?limit=3"
      assert title(view) == four.name

      assert reads() == [1]

      # The fourth product is not in the kept page, so its page has no arrows.
      refute has_element?(view, "[data-neighbours]")

      # Nothing is left but the skipped product, so the host goes to its list.
      view |> element("button", "Done") |> render_click()
      assert assert_patch(view) == ~p"/test/neighbour_queue"
      assert reads() == [1, 1]
      assert has_element?(view, "td", two.name)
    end

    test "moves on within a ticked saved filter, on a page opened from a link", ctx do
      %{conn: conn, admin: admin} = ctx
      [one, _left_out, three] = products(ctx, ["Lamp 01 keep", "Lamp 02", "Lamp 03 keep"])
      saved = saved_filter(admin, "Kept", [row("name", "contains", "keep")])
      query = "selected_filters=#{saved.id}&sort=name"

      {:ok, view, _html} =
        conn |> log_in(admin) |> live("/test/neighbour_queue/#{one.id}?#{query}")

      view |> element("button", "Done") |> render_click()
      assert assert_patch(view) == "/test/neighbour_queue/#{three.id}?#{query}"
      assert title(view) == three.name
    end

    test "moves on within a ticked saved filter, by a fresh read from its list", ctx do
      %{conn: conn, admin: admin} = ctx
      [one, _left_out, three] = products(ctx, ["Lamp 01 keep", "Lamp 02", "Lamp 03 keep"])
      saved = saved_filter(admin, "Kept", [row("name", "contains", "keep")])
      query = "limit=1&selected_filters=#{saved.id}&sort=name"

      {:ok, view, _html} = conn |> log_in(admin) |> live("/test/neighbour_queue?#{query}")
      open_row(view, one)
      count_reads(admin)

      # The kept page holds one row, so the next one comes from a read.
      view |> element("button", "Done") |> render_click()
      assert %URI{path: path} = view |> assert_patch() |> URI.parse()
      assert path == "/test/neighbour_queue/#{three.id}"
      assert title(view) == three.name
      assert reads() != []
    end
  end

  describe "a visitor who reads only some of the rows" do
    setup %{admin: admin} do
      mine = store(actor: admin)
      %{mine: mine, theirs: store(actor: admin), member: user(:admin, store: mine)}
    end

    test "steps through their own rows only", ctx do
      %{conn: conn, member: member, mine: mine, theirs: theirs} = ctx
      [first] = products(ctx, ["Lamp 01"], store: mine)
      [hidden] = products(ctx, ["Lamp 02"], store: theirs)
      [second] = products(ctx, ["Lamp 03"], store: mine)

      {:ok, view, _html} = conn |> log_in(member) |> live(~p"/products")
      open_row(view, first)

      assert counter(view) == "1 of 2"
      assert go(view, "next") == ~p"/products/#{second.id}"
      assert disabled?(view, "next")
      refute render(view) =~ hidden.id
    end

    test "crosses a page by their own read", ctx do
      %{conn: conn, member: member, mine: mine, theirs: theirs} = ctx
      [first, second] = products(ctx, numbered("Lamp", 1..2), store: mine)
      [hidden] = products(ctx, ["Lamp 03"], store: theirs)
      [third] = products(ctx, ["Lamp 04"], store: mine)

      {:ok, view, _html} = conn |> log_in(member) |> live(~p"/products?limit=2")
      open_row(view, second)
      assert has_element?(view, ~s(a[data-neighbour="previous"][href*="#{first.id}"]))

      assert go(view, "next") == ~p"/products/#{third.id}?limit=2&page=2"
      assert counter(view) == "3 of 3"
      refute render(view) =~ hidden.id
    end
  end

  describe "in Arabic" do
    test "the counter and the arrows read in the visitor's language", ctx do
      %{conn: conn, admin: admin} = ctx
      [one, _two] = products(ctx, numbered("Lamp", 1..2))
      arabic = Ash.update!(admin, %{locale: :ar}, actor: admin)

      {:ok, view, _html} = conn |> log_in(arabic) |> live(~p"/products")
      view |> element(~s(tr[id="#{one.id}"] a[href^="/products/"])) |> render_click()

      assert counter(view) =~ " من "
      refute counter(view) =~ " of "
      assert has_element?(view, ~s(a[data-neighbour="next"][aria-label="السجل التالي"]))

      assert has_element?(
               view,
               ~s(button[data-neighbour="previous"][disabled][aria-label="السجل السابق"])
             )
    end
  end
end
