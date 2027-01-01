defmodule ExampleWeb.UnionFormsScenarioTest do
  @moduledoc """
  A union field on a default form page: a create page, and an update page
  over a record with no value yet, draw the union's first member, take typing
  into it and save it.

  Over `Example.Test.UnionMarks`, whose `:mark` is a union of a tag (an
  embed) and a plain word, `:marks` a list of the same union, `:word_mark`
  the same members with the word first, and `:card` two members tagged by
  `:kind`; over `Example.Test.RequiredUnionMarks`, whose unions are
  required; and over `Example.Test.TaggedUnionMarks`, whose `:entry` has
  two tagged members that hold different embeds and `:cards` is a list of
  tagged cards.
  """
  use ExampleWeb.FeatureCase, async: true

  import Phoenix.LiveViewTest,
    only: [
      live: 2,
      form: 3,
      element: 2,
      render_change: 2,
      render_click: 1,
      render_submit: 1,
      render_submit: 2,
      has_element?: 2
    ]

  alias Example.Test.{RequiredUnionMarks, TaggedUnionMarks, UnionMarks}

  @form "form[phx-submit=save]"

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  defp stored(resource \\ UnionMarks, code) do
    resource
    |> Ash.Query.filter_input(%{code: code})
    |> Ash.read_one!(authorize?: false)
  end

  defp tag(text), do: %Ash.Union{type: :tag, value: %UnionMarks.Tag{text: text}}

  defp plain(nil), do: nil
  defp plain(%Ash.Union{type: type, value: %UnionMarks.Tag{text: text}}), do: {type, text}
  defp plain(%Ash.Union{type: type, value: %UnionMarks.Card{text: text}}), do: {type, text}
  defp plain(%Ash.Union{type: type, value: %TaggedUnionMarks.Line{text: text}}), do: {type, text}
  defp plain(%Ash.Union{type: type, value: %TaggedUnionMarks.Count{size: size}}), do: {type, size}
  defp plain(%Ash.Union{type: type, value: value}), do: {type, value}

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

  test "a create page that leaves every union empty saves none of them", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/union_marks/create")
    code = unique("UM")
    params = %{"code" => code}

    view |> form(@form, form: params) |> render_change(%{"form" => params})
    view |> form(@form, form: params) |> render_submit()

    assert %{mark: nil, word_mark: nil, card: nil} = stored(code)
  end

  test "a create page saves what is typed into a word-first and a tagged union",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/union_marks/create")
    code = unique("UM")

    params = %{
      "code" => code,
      "word_mark" => %{"value" => "plain"},
      "card" => %{"text" => "ace"}
    }

    view |> form(@form, form: params) |> render_change(%{"form" => params})
    view |> form(@form, form: params) |> render_submit()

    record = stored(code)
    assert plain(record.word_mark) == {:word, "plain"}
    assert plain(record.card) == {:a, "ace"}
  end

  test "an update page over a record with no union values edits another field only",
       %{conn: conn} do
    record = Ash.create!(UnionMarks, %{code: unique("UM")}, authorize?: false)
    {:ok, view, _html} = live(conn, "/test/union_marks/#{record.id}/update")
    code = unique("UM")
    params = %{"code" => code}

    view |> form(@form, form: params) |> render_change(%{"form" => params})
    view |> form(@form, form: params) |> render_submit()

    assert %{mark: nil, word_mark: nil, card: nil} = stored(code)
  end

  test "a create page that leaves required unions empty says so and saves nothing",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/required_union_marks/create")
    code = unique("UM")
    params = %{"code" => code}

    view |> form(@form, form: params) |> render_change(%{"form" => params})
    html = view |> form(@form, form: params) |> render_submit()

    assert html =~ "is required"
    assert stored(RequiredUnionMarks, code) == nil
  end

  test "a create page saves typed required unions and embed posted with no change first",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/required_union_marks/create")
    code = unique("UM")

    params = %{
      "code" => code,
      "word_mark" => %{"value" => "plain"},
      "card" => %{"text" => "ace"},
      "note" => %{"text" => "memo"}
    }

    view |> form(@form, form: params) |> render_submit()

    record = stored(RequiredUnionMarks, code)
    assert plain(record.word_mark) == {:word, "plain"}
    assert plain(record.card) == {:a, "ace"}
    assert record.note.text == "memo"
  end

  test "required errors follow the typing of the change that is posted", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/required_union_marks/create")
    code = unique("UM")

    assert view |> form(@form, form: %{"code" => code}) |> render_submit() =~ "is required"

    typed = %{
      "code" => code,
      "word_mark" => %{"value" => "plain"},
      "card" => %{"text" => "ace"},
      "note" => %{"text" => "memo"}
    }

    refute view |> form(@form, form: typed) |> render_change(%{"form" => typed}) =~
             "is required"
  end

  test "picking the second member's tag on a new tagged union switches to it and saves it",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/union_marks/create")
    code = unique("UM")
    picked = %{"code" => code, "card" => %{"kind" => "b"}}

    view |> form(@form, form: %{"code" => code}) |> render_change(%{"form" => picked})
    assert has_element?(view, ~s(input[name="form[card][kind]"][value="b"]))

    typed = %{"code" => code, "card" => %{"kind" => "b", "text" => "bee"}}
    view |> form(@form, form: typed) |> render_change(%{"form" => typed})
    view |> form(@form, form: typed) |> render_submit()

    assert plain(stored(code).card) == {:b, "bee"}
  end

  test "picking another member's tag on a stored tagged union switches to it and saves it",
       %{conn: conn} do
    record =
      Ash.create!(UnionMarks, %{code: unique("UM"), card: %{kind: :a, text: "ace"}},
        authorize?: false
      )

    {:ok, view, _html} = live(conn, "/test/union_marks/#{record.id}/update")
    code = unique("UM")
    picked = %{"code" => code, "card" => %{"kind" => "b", "text" => "bee"}}

    typed = %{"code" => code, "card" => %{"text" => "bee"}}

    view |> form(@form, form: typed) |> render_change(%{"form" => picked})
    assert has_element?(view, ~s(input[name="form[card][kind]"][value="b"]))
    view |> form(@form, form: typed) |> render_submit()

    assert plain(stored(code).card) == {:b, "bee"}
  end

  test "picking another member's tag on a new union of different embeds draws and saves it",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/tagged_union_marks/create")
    code = unique("UM")
    picked = %{"code" => code, "entry" => %{"kind" => "count"}}

    view |> form(@form, form: %{"code" => code}) |> render_change(%{"form" => picked})
    assert has_element?(view, ~s(input[name="form[entry][size]"]))
    refute has_element?(view, ~s(input[name="form[entry][text]"]))

    typed = %{"code" => code, "entry" => %{"size" => "3"}}
    view |> form(@form, form: typed) |> render_change(%{"form" => typed})
    view |> form(@form, form: typed) |> render_submit()

    assert plain(stored(TaggedUnionMarks, code).entry) == {:count, 3}
  end

  test "picking another member's tag on a stored union of different embeds saves it",
       %{conn: conn} do
    entry = %{kind: :line, text: "hello"}
    record = Ash.create!(TaggedUnionMarks, %{code: unique("UM"), entry: entry}, authorize?: false)

    {:ok, view, _html} = live(conn, "/test/tagged_union_marks/#{record.id}/update")
    code = unique("UM")

    view
    |> form(@form, form: %{"code" => code})
    |> render_change(%{"form" => %{"code" => code, "entry" => %{"kind" => "count"}}})

    typed = %{"code" => code, "entry" => %{"size" => "3"}}
    view |> form(@form, form: typed) |> render_change(%{"form" => typed})
    view |> form(@form, form: typed) |> render_submit()

    assert plain(stored(TaggedUnionMarks, code).entry) == {:count, 3}
  end

  # AshPhoenix validates a matched list row without the transform that the
  # row's new member would bring, so the member's tag is written back over
  # the picked one. Same on ash_phoenix main.
  @tag skip: "AshPhoenix keeps a list row's first union member"
  test "picking another member's tag on a union list row switches it", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/test/tagged_union_marks/create")
    code = unique("UM")

    view |> element(~s([phx-click="add-form"][phx-value-path="form[cards]"])) |> render_click()

    picked = %{"code" => code, "cards" => %{"0" => %{"kind" => "b", "text" => "bee"}}}
    view |> form(@form, form: %{"code" => code}) |> render_change(%{"form" => picked})
    assert has_element?(view, ~s(input[name="form[cards][0][kind]"][value="b"]))
    view |> form(@form, form: %{"code" => code}) |> render_submit(%{"form" => picked})

    assert [%Ash.Union{type: :b}] = stored(TaggedUnionMarks, code).cards
  end

  test "a stored member switched to another tag and saved with nothing typed opens again",
       %{conn: conn} do
    entry = %{kind: :line, text: "hi"}

    record =
      Ash.create!(TaggedUnionMarks, %{code: unique("UM"), entry: entry}, authorize?: false)

    path = "/test/tagged_union_marks/#{record.id}/update"
    {:ok, view, _html} = live(conn, path)
    code = unique("UM")
    params = %{"code" => code}

    view
    |> form(@form, form: params)
    |> render_change(%{"form" => %{"code" => code, "entry" => %{"kind" => "count"}}})

    view |> form(@form, form: params) |> render_submit()

    assert plain(stored(TaggedUnionMarks, code).entry) == {:count, nil}

    {:ok, view, _html} = live(conn, path)
    typed = %{"code" => code, "entry" => %{"size" => "4"}}
    view |> form(@form, form: typed) |> render_change(%{"form" => typed})
    view |> form(@form, form: typed) |> render_submit()

    assert plain(stored(TaggedUnionMarks, code).entry) == {:count, 4}
  end
end
