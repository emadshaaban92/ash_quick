defmodule ExampleWeb.UnionFormsScenarioTest do
  @moduledoc """
  A union field on a default form page: a create page, and an update page
  over a record with no value yet, draw the union's first member, take typing
  into it and save it.

  Over `Example.Test.UnionMarks`, whose `:mark` is a union of a tag (an
  embed) and a plain word, and whose `:marks` is a list of the same union.
  """
  use ExampleWeb.FeatureCase, async: true

  import Phoenix.LiveViewTest,
    only: [live: 2, form: 3, element: 2, render_change: 2, render_click: 1, render_submit: 1]

  alias Example.Test.UnionMarks

  @form "form[phx-submit=save]"

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  defp stored(code) do
    UnionMarks
    |> Ash.Query.filter_input(%{code: code})
    |> Ash.read_one!(authorize?: false)
  end

  defp tag(text), do: %Ash.Union{type: :tag, value: %UnionMarks.Tag{text: text}}

  defp plain(nil), do: nil
  defp plain(%Ash.Union{type: type, value: %UnionMarks.Tag{text: text}}), do: {type, text}

  test "a create page takes typing into the union and saves it", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/union_marks/create")
    code = unique("UM")
    params = %{"code" => code, "mark" => %{"text" => "red"}}

    view |> form(@form, form: %{"code" => code}) |> render_change(%{"form" => params})
    view |> form(@form, form: params) |> render_submit()

    assert plain(stored(code).mark) == {:tag, "red"}
  end

  test "a create page that leaves the union empty saves no value", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/union_marks/create")
    code = unique("UM")

    view |> form(@form, form: %{"code" => code}) |> render_change(%{"form" => %{"code" => code}})
    view |> form(@form, form: %{"code" => code}) |> render_submit()

    assert stored(code).mark == nil
  end

  test "an update page over a record with no union value saves typing into it",
       %{conn: conn} do
    code = unique("UM")
    record = Ash.create!(UnionMarks, %{code: code}, authorize?: false)
    {:ok, view, _html} = live(conn, "/test/union_marks/#{record.id}/update")
    params = %{"mark" => %{"text" => "blue"}}

    view |> form(@form, form: params) |> render_change(%{"form" => params})
    view |> form(@form, form: params) |> render_submit()

    assert plain(stored(code).mark) == {:tag, "blue"}
  end

  test "an update page over a stored union value keeps it on a plain save", %{conn: conn} do
    code = unique("UM")
    record = Ash.create!(UnionMarks, %{code: code, mark: tag("green")}, authorize?: false)
    {:ok, view, _html} = live(conn, "/test/union_marks/#{record.id}/update")

    view |> form(@form, form: %{"code" => code}) |> render_change(%{"form" => %{"code" => code}})
    view |> form(@form, form: %{"code" => code}) |> render_submit()

    assert plain(stored(code).mark) == {:tag, "green"}
  end

  test "an update page that clears a stored union member saves it and opens again",
       %{conn: conn} do
    code = unique("UM")
    record = Ash.create!(UnionMarks, %{code: code, mark: tag("green")}, authorize?: false)
    path = "/test/union_marks/#{record.id}/update"
    cleared = %{"code" => code, "mark" => %{"text" => ""}}

    {:ok, view, _html} = live(conn, path)
    view |> form(@form, form: cleared) |> render_change(%{"form" => cleared})
    view |> form(@form, form: cleared) |> render_submit()

    assert plain(stored(code).mark) == {:tag, nil}

    typed = %{"code" => code, "mark" => %{"text" => "teal"}}
    {:ok, view, _html} = live(conn, path)
    view |> form(@form, form: typed) |> render_change(%{"form" => typed})
    view |> form(@form, form: typed) |> render_submit()

    assert plain(stored(code).mark) == {:tag, "teal"}
  end

  test "a row added to a union list takes typing and saves it", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/union_marks/create")
    code = unique("UM")

    view
    |> element(~s|button[phx-click="add-form"][phx-value-path="form[marks]"]|)
    |> render_click()

    params = %{"code" => code, "marks" => %{"0" => %{"text" => "gold"}}}
    view |> form(@form, form: params) |> render_change(%{"form" => params})
    view |> form(@form, form: params) |> render_submit()

    assert Enum.map(stored(code).marks, &plain/1) == [{:tag, "gold"}]
  end
end
