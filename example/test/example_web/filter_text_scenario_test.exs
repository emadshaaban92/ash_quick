defmodule ExampleWeb.FilterTextScenarioTest do
  @moduledoc """
  `AshQuick.FilterText` on a page of the host's own,
  `Example.Test.FilterShelfLive`: the page keeps a filter as text, shows
  the records it selects for the reader, says what it does, and links to
  the list filtered by it. A reader who may not see a field the filter
  names gets the rest of it, and the page is told.

  `Example.Test.FilterFields` holds the rows, in ETS, shared with other
  async cases, so each test matches codes it made unique.
  """
  use ExampleWeb.FeatureCase, async: true

  alias AshQuick.FilterText
  alias Example.Test.FilterFields

  @page "/test/filter_shelf"

  # A salary no other text on the page holds, so its absence means something.
  @salary 73_519

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  test "the page shows the records a kept filter selects, and links to the list", %{conn: conn} do
    prefix = unique("FT")
    kept = filter_field(code: "#{prefix}-kept")
    other = filter_field(code: "x#{prefix}-other")

    {:ok, view, _html} = live(conn, @page)
    refute has_element?(view, "#shelf-summary")

    set_row(view, form_row(view), "code", "starts_with", prefix)
    view |> element("#custom-filter-form") |> render_submit()

    assert texts(view, "#shelf-records li") == [kept.code]
    refute has_element?(view, "#shelf-dropped")

    assert texts(view, "#shelf-summary [data-filter-chip]") == [
             "Reference code starts with #{prefix}"
           ]

    [href] = attribute(view, "#shelf-list", "href")
    {:ok, list, _html} = live(conn, href)
    cells = texts(list, "td")
    assert kept.code in cells
    refute other.code in cells
    refute render(list) =~ "couldn&#39;t be applied"
  end

  test "a shelf inside a shelf keeps a record only when both filters keep it", %{conn: conn} do
    prefix = unique("FT")
    both = filter_field(code: "#{prefix}-both", salary: @salary + 1)
    _low = filter_field(code: "#{prefix}-low", salary: 5)
    _elsewhere = filter_field(code: "x#{prefix}-elsewhere", salary: @salary + 1)

    {:ok, inside} = FilterText.narrow(nil, :code, :starts_with, prefix)
    {:ok, own} = FilterText.narrow(nil, :salary, :gt, @salary)

    {:ok, view, _html} = live(conn, @page <> "?" <> URI.encode_query(inside: inside, filter: own))

    assert texts(view, "#shelf-records li") == [both.code]
    refute has_element?(view, "#shelf-dropped")

    assert texts(view, "#shelf-summary [data-filter-chip]") == [
             "Reference code starts with #{prefix}",
             "Salary > 73,519"
           ]

    # The list opened by the link reads the joined filter as the page did.
    [href] = attribute(view, "#shelf-list", "href")
    {:ok, list, _html} = live(conn, href)
    assert [both.code] == list |> texts("td") |> Enum.filter(&(&1 =~ prefix))
    refute render(list) =~ "couldn&#39;t be applied"
  end

  test "a row is added to the kept filter, once", %{conn: conn} do
    prefix = unique("FT")
    active = filter_field(code: "#{prefix}-active", active: true)
    idle = filter_field(code: "#{prefix}-idle", active: false)
    {:ok, kept} = FilterText.narrow(nil, :code, :starts_with, prefix)

    {:ok, view, _html} = live(conn, @page <> "?" <> URI.encode_query(filter: kept))
    assert texts(view, "#shelf-records li") == [active.code, idle.code]

    view |> element("#only-active") |> render_click()

    assert texts(view, "#shelf-records li") == [active.code]
    chips = ["Reference code starts with #{prefix}", "Active = Yes"]
    assert texts(view, "#shelf-summary [data-filter-chip]") == chips

    view |> element("#only-active") |> render_click()
    assert texts(view, "#shelf-summary [data-filter-chip]") == chips
  end

  test "a reader who may not see a field gets the filter without its row, and the page is told",
       %{conn: conn, viewer: viewer} do
    prefix = unique("FT")
    high = filter_field(code: "#{prefix}-high", salary: @salary + 1)
    low = filter_field(code: "#{prefix}-low", salary: 5)

    {:ok, kept} = FilterText.narrow(nil, :code, :starts_with, prefix)
    {:ok, kept} = FilterText.narrow(kept, :salary, :gt, @salary)
    path = @page <> "?" <> URI.encode_query(filter: kept)

    # The admin who kept it reads both rows of it.
    {:ok, view, _html} = live(conn, path)
    assert texts(view, "#shelf-records li") == [high.code]
    refute has_element?(view, "#shelf-dropped")

    {:ok, view, html} = build_conn() |> log_in(viewer) |> live(path)

    # Ash reads a hidden field as `nil`, so the salary row would keep no
    # record for this reader. Left out, the rest of the filter still reads.
    assert texts(view, "#shelf-records li") == [high.code, low.code]
    assert has_element?(view, "#shelf-dropped")

    # Neither the hidden field nor the value kept for it reaches this reader.
    refute html =~ "Salary"
    refute html =~ "73,519"
    refute html =~ "73519"

    assert texts(view, "#shelf-summary [data-filter-chip]") == [
             "Reference code starts with #{prefix}"
           ]
  end

  test "a filter of only rows the reader may not use narrows nothing, and the page is told",
       %{viewer: viewer} do
    {:ok, kept} = FilterText.narrow(nil, :salary, :gt, @salary)
    scope = scope_for(viewer)

    assert {:dropped, query} =
             FilterText.query(FilterFields, kept, scope, filterable: [:code, :salary])

    assert query.filter == nil
  end

  test "a row on a field outside `filterable` is left out", %{admin: admin} do
    prefix = unique("FT")
    {:ok, kept} = FilterText.narrow(nil, :code, :starts_with, prefix)
    {:ok, kept} = FilterText.narrow(kept, :salary, :gt, @salary)
    scope = scope_for(admin)

    assert {:ok, _query} = FilterText.query(FilterFields, kept, scope)

    assert {:ok, _query} =
             FilterText.query(FilterFields, kept, scope, filterable: [:code, :salary])

    assert {:dropped, query} = FilterText.query(FilterFields, kept, scope, filterable: [:code])

    low = filter_field(code: "#{prefix}-low", salary: 5)
    assert [low.code] == query |> Ash.read!(scope: scope) |> Enum.map(& &1.code)
  end

  test "the query a page already narrowed stays narrowed", %{admin: admin} do
    require Ash.Query
    prefix = unique("FT")
    filter_field(code: "#{prefix}-a", active: true)
    idle = filter_field(code: "#{prefix}-b", active: false)
    {:ok, kept} = FilterText.narrow(nil, :code, :starts_with, prefix)
    scope = scope_for(admin)

    narrowed = Ash.Query.filter(FilterFields, active == false)

    assert {:ok, query} = FilterText.query(narrowed, kept, scope)
    assert [idle.code] == query |> Ash.read!(scope: scope) |> Enum.map(& &1.code)
  end

  test "a value its field cannot take matches nothing, or fails the read", %{admin: admin} do
    {:ok, kept} = FilterText.narrow(nil, :id, :equals, "not-a-uuid")
    scope = scope_for(admin)

    # Ash on ETS compares the text as it is.
    assert {:ok, query} = FilterText.query(FilterFields, kept, scope)
    assert {:ok, []} = Ash.read(query, scope: scope)

    # Postgres refuses to cast it.
    assert {:ok, query} = FilterText.query(Example.Catalog.Product, kept, scope)
    assert {:error, %Ash.Error.Invalid{}} = Ash.read(query, scope: scope)
  end

  test "text that is no filter gives no shelf", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page <> "?filter=not-a-filter")

    assert texts(view, "#shelf-refused") == ["No shelf: invalid"]
    assert texts(view, "#shelf-records li") == []
    refute has_element?(view, "#shelf-summary")
  end

  test "an action that is no read of the resource is refused", %{admin: admin} do
    assert_raise ArgumentError, ~r/no read action named :create/, fn ->
      FilterText.query(FilterFields, nil, scope_for(admin), action: :create)
    end
  end

  defp scope_for(actor), do: Example.Scope.new(actor: actor)

  defp filter_field(attrs), do: Ash.create!(FilterFields, Map.new(attrs), authorize?: false)

  defp set_row(view, uuid, field, operator, value) do
    filter_change(view, "field_name-#{uuid}", field)
    filter_change(view, "operator-#{uuid}", operator)
    filter_change(view, "value-#{uuid}", value)
  end

  defp form_row(view) do
    [name] = attribute(view, "select[name^='field_name-']", "name")
    String.replace_prefix(name, "field_name-", "")
  end

  defp filter_change(view, name, value) do
    view
    |> element("#custom-filter-form")
    |> render_change(%{"_target" => [name], name => value})
  end

  defp attribute(view, selector, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end
end
