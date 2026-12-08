defmodule ExampleWeb.FilterFormScenarioTest do
  @moduledoc """
  `AshQuick.LiveView.Components.FilterForm` on a page of the host's own,
  `Example.Test.KeptFilterLive`: the page is handed the applied filter as
  text, a list opened with that text shows the rows it keeps, and the form
  opens again with it.

  `Example.Test.FilterFields` holds the rows, in ETS, shared with other
  async cases, so each test matches codes it made unique.
  """
  use ExampleWeb.FeatureCase, async: true

  alias Example.Test.FilterFields

  @page "/test/kept_filter"

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  test "the page keeps the applied filter, and a list opens filtered by it", %{conn: conn} do
    prefix = unique("KF")
    kept = filter_field(code: "#{prefix}-kept")
    dropped = filter_field(code: "x#{prefix}-dropped")

    {:ok, view, _html} = live(conn, @page)

    assert has_element?(view, "#no-kept-filter")
    assert has_element?(view, "#custom-filter-form button[type=submit]", "Keep filter")
    assert "Reference code" in texts(view, "select[name^='field_name-'] option")

    set_row(view, form_row(view), "code", "starts_with", prefix)
    view |> element("#custom-filter-form") |> render_submit()

    assert texts(view, "#applied") == ["Applied 1 times"]
    [href] = attribute(view, "#kept-filter", "href")

    {:ok, list, _html} = live(conn, href)
    cells = texts(list, "td")
    assert kept.code in cells
    refute dropped.code in cells
    refute render(list) =~ "couldn&#39;t be applied"

    # The form reads back the filter the page now holds.
    assert attribute(view, "input[name='value-#{form_row(view)}']", "value") == [prefix]
  end

  test "a filter copied from a list's link opens in the form", %{conn: conn} do
    prefix = unique("KF")
    {:ok, list, _html} = live(conn, "/test/filter_fields?show_custom_filter=true")
    set_row(list, form_row(list), "code", "starts_with", prefix)
    list |> element("#custom-filter-form") |> render_submit()
    render(list)
    %{"custom_filter" => copied} = list |> assert_patch() |> URI.parse() |> query()

    {:ok, view, _html} = live(conn, @page <> "?" <> URI.encode_query(filter: copied))

    assert attribute(view, "input[name='value-#{form_row(view)}']", "value") == [prefix]

    # Applied unchanged, the page is handed the same text.
    view |> element("#custom-filter-form") |> render_submit()
    [href] = attribute(view, "#kept-filter", "href")
    assert %{"custom_filter" => ^copied} = href |> URI.parse() |> query()
  end

  test "text that is no filter opens one empty row, and the form says so", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page <> "?filter=not-a-filter")

    assert [_one] = rows(view)
    assert attribute(view, "input[name^='value-']", "value") == [""]
    assert has_element?(view, "#custom-filter-refused")
  end

  test "a kept row on a field the visitor may not see is left out", %{
    conn: conn,
    viewer: viewer
  } do
    prefix = unique("KF")
    {:ok, view, _html} = live(conn, @page)
    uuid = form_row(view)
    set_row(view, uuid, "code", "starts_with", prefix)
    view |> element("#custom-filter-form button", "Filter") |> render_click()
    [_, second] = rows(view)
    set_row(view, second, "salary", "gt", "10")
    view |> element("#custom-filter-form") |> render_submit()
    [href] = attribute(view, "#kept-filter", "href")
    %{"custom_filter" => kept} = href |> URI.parse() |> query()

    {:ok, view, _html} =
      build_conn() |> log_in(viewer) |> live(@page <> "?" <> URI.encode_query(filter: kept))

    assert [row] = rows(view)
    assert attribute(view, "input[name='value-#{row}']", "value") == [prefix]
    assert has_element?(view, "#custom-filter-refused")

    view |> element("#custom-filter-form") |> render_submit()
    refute has_element?(view, "#custom-filter-refused")
    [href] = attribute(view, "#kept-filter", "href")
    %{"custom_filter" => applied} = href |> URI.parse() |> query()

    {:ok, list, _html} =
      build_conn()
      |> log_in(viewer)
      |> live("/test/filter_fields?" <> URI.encode_query(custom_filter: applied))

    refute render(list) =~ "couldn&#39;t be applied"
  end

  test "a value its field cannot take is named, and the page is told nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page)
    uuid = form_row(view)

    set_row(view, uuid, "salary", "gt", "ten")
    view |> element("#custom-filter-form") |> render_submit()

    assert texts(view, "#value-error-#{uuid}") == ["is invalid"]
    assert texts(view, "#applied") == ["Applied 0 times"]
    assert has_element?(view, "#no-kept-filter")
  end

  test "applied with no value, the page is handed no filter", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page)
    set_row(view, form_row(view), "code", "starts_with", unique("KF"))
    view |> element("#custom-filter-form") |> render_submit()
    assert has_element?(view, "#kept-filter")

    filter_change(view, "value-#{form_row(view)}", "")
    view |> element("#custom-filter-form") |> render_submit()

    assert texts(view, "#applied") == ["Applied 2 times"]
    assert has_element?(view, "#no-kept-filter")
  end

  test "Reset empties the rows and leaves what the page keeps", %{conn: conn} do
    prefix = unique("KF")
    {:ok, view, _html} = live(conn, @page)
    set_row(view, form_row(view), "code", "starts_with", prefix)
    view |> element("#custom-filter-form") |> render_submit()

    view |> element("#custom-filter-form button", "Reset") |> render_click()

    assert [uuid] = rows(view)
    assert attribute(view, "input[name='value-#{uuid}']", "value") == [""]
    assert texts(view, "#applied") == ["Applied 1 times"]
    assert has_element?(view, "#kept-filter")
  end

  test "rows being edited stay when the page renders for another reason", %{conn: conn} do
    {:ok, view, _html} = live(conn, @page)
    uuid = form_row(view)
    set_row(view, uuid, "code", "starts_with", "half typed")

    view |> element("#count") |> render_click()

    # The form is handed new assigns, with the same filter among them.
    assert texts(view, "#count") == ["Count 1"]
    assert "Active (1)" in texts(view, "select[name^='field_name-'] option")
    assert attribute(view, "input[name='value-#{uuid}']", "value") == ["half typed"]
  end

  test "a field the actor may not see is not offered", %{conn: conn, viewer: viewer} do
    {:ok, admin_view, _html} = live(conn, @page)
    assert "salary" in attribute(admin_view, "select[name^='field_name-'] option", "value")

    {:ok, view, _html} = build_conn() |> log_in(viewer) |> live(@page)
    offered = attribute(view, "select[name^='field_name-'] option", "value")

    assert "code" in offered
    refute "salary" in offered
  end

  defp filter_field(attrs), do: Ash.create!(FilterFields, Map.new(attrs), authorize?: false)

  defp set_row(view, uuid, field, operator, value) do
    filter_change(view, "field_name-#{uuid}", field)
    filter_change(view, "operator-#{uuid}", operator)
    filter_change(view, "value-#{uuid}", value)
  end

  defp form_row(view) do
    [uuid] = rows(view)
    uuid
  end

  defp rows(view) do
    view
    |> attribute("select[name^='field_name-']", "name")
    |> Enum.map(&String.replace_prefix(&1, "field_name-", ""))
  end

  defp filter_change(view, name, value) do
    view
    |> element("#custom-filter-form")
    |> render_change(%{"_target" => [name], name => value})
  end

  defp query(%URI{query: query}), do: URI.decode_query(query)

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
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
