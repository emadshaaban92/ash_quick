defmodule ExampleWeb.EnumScenarioTest do
  @moduledoc """
  A field with a fixed set of values, an `Ash.Type.Enum` or an atom with
  `one_of`, is picked from a select, filtered on from the list's filter, and
  shown under its labels. An enum's labels are its own, which here are not
  the values humanized (`:live` is "On air"). An atom without `one_of` holds
  no fixed set, and is typed in. A list of them has no input a form could save
  it through, so a QuickView offering one on a form refuses to compile
  (`AshQuick.LiveView.ListInputsTest` in the library).

  `Example.Test.EnumPicks` holds the fields, one of each kind.
  """
  use ExampleWeb.FeatureCase, async: true

  alias Example.Test.EnumPicks
  alias ExampleWeb.FilterPicker
  alias ExampleWeb.PickerDriver

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  describe "the form" do
    test "offers the enum's labels, and a search matches what they say", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/test/enum_picks/create")

      assert offered(view, "stage") == ["Being written", "On air", "Archived"]
      assert offered(view, "stage", "AIR") == ["On air"]
      assert offered(view, "stage", "live") == []

      assert offered(view, "channels") == ["E-mail", "Text message"]
      assert offered(view, "channels", "text") == ["Text message"]

      assert offered(view, "phase") == ["Open", "Closed now"]
      assert offered(view, "size") == ["Small", "Extra Large"]
    end

    test "types in an atom that holds no fixed set, and saves it", %{conn: conn} do
      code = unique("E")
      {:ok, view, html} = live(conn, "/test/enum_picks/create?action=jot")

      assert html =~ ~s(id="form_mood")
      refute html =~ "form_mood-picker"

      pick(view, "stage", "On air")

      view
      |> form("form[phx-submit=save]", %{"form" => %{"code" => code, "mood" => "sunny"}})
      |> render_submit()

      assert [%{mood: :sunny}] = Ash.read!(EnumPicks) |> by_code(code)
    end

    test "saves the values picked from the selects", %{conn: conn} do
      code = unique("E")
      {:ok, view, _html} = live(conn, "/test/enum_picks/create")

      pick(view, "stage", "On air")
      pick(view, "channels", "Text message")
      pick(view, "channels", "E-mail")
      pick(view, "phase", "Closed now")

      view
      |> form("form[phx-submit=save]", %{"form" => %{"code" => code}})
      |> render_submit()

      assert [%{stage: :live, channels: [:sms, :email], phase: "closed_now"}] =
               Ash.read!(EnumPicks) |> by_code(code)
    end

    test "on an update, shows the stored values as picked and lists them first",
         %{conn: conn} do
      record = picks(:live, [:sms], phase: "closed_now")
      {:ok, view, _html} = live(conn, "/test/enum_picks/#{record.id}/update")

      assert picked(view, "stage") == ["live"]
      assert picked(view, "channels") == ["sms"]
      assert picked(view, "phase") == ["closed_now"]
      assert PickerDriver.picked(view, "form_channels-picker") == ["Text message"]

      assert offered(view, "stage") == ["On air", "Being written", "Archived"]
      assert offered(view, "channels") == ["Text message", "E-mail"]
      assert offered(view, "phase") == ["Closed now", "Open"]

      pick(view, "channels", "E-mail")
      view |> form("form[phx-submit=save]") |> render_submit()

      assert %{stage: :live, channels: [:sms, :email], phase: "closed_now"} =
               Ash.get!(EnumPicks, record.id)
    end
  end

  test "the list and the details page show the labels", %{conn: conn} do
    record = picks(:live, [:sms, :email], phase: "closed_now", size: :extra_large)

    conn
    |> visit(~p"/test/enum_picks")
    |> assert_has("td", text: "On air")
    |> assert_has("td", text: "Text message")
    |> assert_has("td", text: "E-mail")
    |> assert_has("td", text: "Closed now")
    |> assert_has("td", text: "Extra Large")
    |> visit(~p"/test/enum_picks/#{record.id}")
    |> assert_has("*", text: "On air")
    |> assert_has("*", text: "Text message")
    |> assert_has("*", text: "E-mail")
    |> assert_has("*", text: "Closed now")
    |> assert_has("*", text: "Extra Large")
    |> refute_has("*", text: "Live", exact: true)
    |> refute_has("*", text: "closed_now", exact: true)
  end

  describe "the list's filter" do
    # Is Empty and Is Not Empty only where the field can be empty: a stage is
    # required.
    test "offers each field with a fixed set by its labels, and =, !=, Any Of and None Of", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, "/test/enum_picks?show_custom_filter=true")
      uuid = filter_uuid(view)
      emptiness = ["Is Empty", "Is Not Empty"]

      for {field, labels, extra} <- [
            {"stage", ["Being written", "On air", "Archived"], []},
            {"phase", ["Open", "Closed now"], emptiness},
            {"size", ["Small", "Extra Large"], emptiness}
          ] do
        filter_change(view, "field_name-#{uuid}", field)

        assert texts(view, "select[name='operator-#{uuid}'] option") ==
                 ["=", "!=", "Any Of", "None Of" | extra]

        assert texts(view, "select[name='value-#{uuid}'] option") == ["" | labels]
      end
    end

    # Channels is a list of an enum, so the rows kept are those holding any
    # channel picked, each named by the enum's label.
    test "offers a list of enum values by its labels, with Has Any Of", %{conn: conn} do
      email = picks(:draft, [:email, :sms])
      sms = picks(:draft, [:sms])
      none = picks(:draft, [])

      {:ok, view, _html} = live(conn, "/test/enum_picks?show_custom_filter=true")
      uuid = filter_uuid(view)
      filter_change(view, "field_name-#{uuid}", "channels")

      assert texts(view, "select[name='operator-#{uuid}'] option") ==
               ["Has Any Of", "Is Empty", "Is Not Empty"]

      assert FilterPicker.focus_values(view, uuid) == ["E-mail", "Text message"]

      FilterPicker.pick_values(view, uuid, ["E-mail"])
      view |> element("#custom-filter-form") |> render_submit()

      cells = texts(view, "td")
      assert email.code in cells
      refute sms.code in cells
      refute none.code in cells

      assert texts(view, "[data-filter-chip] > span[id$='-text']")
             |> Enum.map(&String.replace(&1, ~r/\s+/, " ")) == ["Channels has any of E-mail"]

      view |> element("a[title='Advanced filters']") |> render_click()
      assert FilterPicker.picked(view, filter_uuid(view)) == ["E-mail"]
    end

    # Any Of picks values as tags, each named by its label, for every kind of
    # fixed set: an enum, a string-valued one, or a new type over a constrained
    # atom.
    test "picks Any Of values by their labels, and shows them back", %{conn: conn} do
      for {field, offered, pick, kept, dropped, chip} <- [
            {"stage", ["Being written", "On air", "Archived"], ["On air", "Archived"],
             [stage: :live], [stage: :draft], "Stage is any of On air, Archived"},
            {"phase", ["Open", "Closed now"], ["Closed now"], [phase: "closed_now"],
             [phase: "open"], "Phase is any of Closed now"},
            {"size", ["Small", "Extra Large"], ["Extra Large"], [size: :extra_large],
             [size: :small], "Size is any of Extra Large"}
          ] do
        kept = picks(:draft, [], kept)
        dropped = picks(:draft, [], dropped)

        {:ok, view, _html} = live(conn, "/test/enum_picks?show_custom_filter=true")
        uuid = filter_uuid(view)
        filter_change(view, "field_name-#{uuid}", field)
        filter_change(view, "operator-#{uuid}", "in")

        assert FilterPicker.focus_values(view, uuid) == offered
        FilterPicker.pick_values(view, uuid, pick)
        view |> element("#custom-filter-form") |> render_submit()

        cells = texts(view, "td")
        assert kept.code in cells, "#{field} dropped #{kept.code}"
        refute dropped.code in cells, "#{field} kept #{dropped.code}"

        assert texts(view, "[data-filter-chip] > span[id$='-text']")
               |> Enum.map(&String.replace(&1, ~r/\s+/, " ")) == [chip]

        view |> element("a[title='Advanced filters']") |> render_click()
        assert FilterPicker.picked(view, filter_uuid(view)) == pick
      end
    end

    # As `!=`, None Of leaves out a row whose field is empty.
    test "picks None Of values by their labels, and keeps the rows holding none of them", %{
      conn: conn
    } do
      small = picks(:draft, [], size: :small)
      large = picks(:draft, [], size: :extra_large)
      unsized = picks(:draft, [])

      {:ok, view, _html} = live(conn, "/test/enum_picks?show_custom_filter=true")
      uuid = filter_uuid(view)
      filter_change(view, "field_name-#{uuid}", "size")
      filter_change(view, "operator-#{uuid}", "not_in")

      assert FilterPicker.focus_values(view, uuid) == ["Small", "Extra Large"]
      FilterPicker.pick_values(view, uuid, ["Extra Large"])
      view |> element("#custom-filter-form") |> render_submit()

      cells = texts(view, "td")
      assert small.code in cells
      refute large.code in cells
      refute unsized.code in cells

      assert texts(view, "[data-filter-chip] > span[id$='-text']")
             |> Enum.map(&String.replace(&1, ~r/\s+/, " ")) == ["Size is none of Extra Large"]

      view |> element("a[title='Advanced filters']") |> render_click()
      assert FilterPicker.picked(view, filter_uuid(view)) == ["Extra Large"]
    end

    test "types in an atom without one_of, and leaves out a list of them", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/test/enum_picks?show_custom_filter=true")
      uuid = filter_uuid(view)

      fields = texts(view, "select[name='field_name-#{uuid}'] option")
      assert "Mood" in fields
      refute "Marks" in fields

      filter_change(view, "field_name-#{uuid}", "mood")

      assert texts(view, "select[name='operator-#{uuid}'] option") ==
               ["=", "!=", "Is Empty", "Is Not Empty"]

      assert texts(view, "input[name='value-#{uuid}']") == [""]
    end

    test "keeps the rows equal to the picked value, or the others with !=", %{conn: conn} do
      for {field, picked, other} <- [
            {"stage", [stage: :live], [stage: :draft]},
            {"phase", [phase: "closed_now"], [phase: "open"]},
            {"size", [size: :extra_large], [size: :small]}
          ] do
        {_key, value} = hd(picked)
        matching = picks(:draft, [], picked)
        others = picks(:live, [], other)

        for {operator, kept, dropped} <- [
              {"equals", matching, others},
              {"not_equals", others, matching}
            ] do
          {:ok, view, _html} = live(conn, "/test/enum_picks?show_custom_filter=true")
          uuid = filter_uuid(view)

          filter_change(view, "field_name-#{uuid}", field)
          filter_change(view, "operator-#{uuid}", operator)
          filter_change(view, "value-#{uuid}", to_string(value))
          view |> element("#custom-filter-form") |> render_submit()

          # Whole cells: a code can be the start of another, and the shared
          # table shows other tests' rows too.
          cells = texts(view, "td")
          assert kept.code in cells, "#{field} #{operator} dropped #{kept.code}"
          refute dropped.code in cells, "#{field} #{operator} kept #{dropped.code}"
        end
      end
    end
  end

  defp picks(stage, channels, extra \\ []) do
    attrs = Map.merge(%{code: unique("E"), stage: stage, channels: channels}, Map.new(extra))
    Ash.create!(EnumPicks, attrs)
  end

  defp by_code(records, code), do: Enum.filter(records, &(&1.code == code))

  # The labels a select lists once opened, and once `search` is typed into it.
  defp offered(view, field, search \\ ""),
    do: PickerDriver.search(view, "form_#{field}-picker", search)

  # Picks the option a select lists under `label`, as its hook does.
  defp pick(view, field, label) do
    PickerDriver.search(view, "form_#{field}-picker")
    PickerDriver.pick(view, "form_#{field}-picker", label)
  end

  # The values a select holds as picked, one hidden input each.
  defp picked(view, field) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("input[type=hidden][name='form[#{field}]'], input[name='form[#{field}][]']")
    |> LazyHTML.attribute("value")
    |> Enum.reject(&(&1 == ""))
  end

  defp filter_uuid(view) do
    [name] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("select[name^='field_name-']")
      |> LazyHTML.attribute("name")

    String.replace_prefix(name, "field_name-", "")
  end

  defp filter_change(view, name, value) do
    view
    |> element("#custom-filter-form")
    |> render_change(%{"_target" => [name], name => value})
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end
end
