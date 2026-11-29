defmodule ExampleWeb.LocaleScenarioTest do
  @moduledoc """
  The language a person's pages render in, and the direction they run.

  Everything AshQuick draws goes through `AshQuick.Gettext` to this
  application's `ExampleWeb.Gettext`, against whatever locale is on the
  process. The locale itself comes off the scope
  (`AshQuick.Scope.locale/1`), and `ExampleWeb.UserAuth` is what puts it there —
  once in the `:assign_scope` plug, for the render the browser gets first, and
  again at the LiveView mount.

  The mount also *pushes* it. The dead render already carried `lang` and `dir`,
  but it ran before the tab said who it is, so an impersonating tab's first
  paint is the real user's language. Only the connected mount knows the answer,
  which is why there is an event at all.

  A reader left on the default is the control throughout: an assertion that
  would pass whatever the locale is fails on them.
  """
  use ExampleWeb.FeatureCase, async: true

  alias Example.Accounts.User

  # AshQuick's own strings, translated in this application's `ash_quick.po`,
  # which started as the Arabic seed AshQuick ships.
  @search_en "Search"
  @search_ar "بحث"
  @export_ar "تصدير"

  describe "setting it" do
    test "an admin picks a language for somebody, and that person's pages turn over", ctx do
      %{conn: conn, admin: admin, editor: editor, viewer: viewer} = ctx

      product(name: "Four-season tent", actor: admin)

      conn
      |> log_in(admin)
      |> visit(~p"/users/#{editor.id}/update")
      # Offered and labelled by its enum, `Example.Accounts.Locale`. Nothing on
      # the QuickView mentions the field.
      |> select_entry("Locale", "العربية")
      |> click_button("Save")

      assert Ash.reload!(editor, authorize?: false).locale == :ar

      # Their chrome is Arabic on a page neither they nor this app wrote a
      # string for.
      conn
      |> log_in(editor)
      |> visit(~p"/products")
      |> assert_has("label", text: @search_ar)
      |> assert_has("*", text: @export_ar)
      |> refute_has("label", text: @search_en)

      # The control: an untouched reader still gets English on the same page, so
      # the assertions above are about the locale.
      conn
      |> log_in(viewer)
      |> visit(~p"/products")
      |> assert_has("label", text: @search_en)
      |> refute_has("label", text: @search_ar)
    end

    test "the connected mount tells the browser, because the first render could not", ctx do
      %{conn: conn, admin: admin, editor: editor} = ctx

      arabic = Ash.update!(editor, %{locale: :ar}, actor: admin)

      {:ok, view, _html} = live(log_in(conn, arabic), ~p"/products")

      # `attachAshQuick` puts these on `<html>`. Without the direction every
      # string is right but the layout runs the wrong way.
      assert_push_event(view, "locale", %{lang: "ar", dir: "rtl"})

      {:ok, english_view, _html} = live(log_in(conn, admin), ~p"/products")
      assert_push_event(english_view, "locale", %{lang: "en", dir: "ltr"})
    end

    test "a language nobody set is the configured default, not nothing", ctx do
      %{conn: conn, viewer: viewer} = ctx

      # `AshQuick.Scope.locale/1` falls back to `AshQuick.Config.locale/0`, so a
      # scope with no locale still resolves to a real one and Gettext is not
      # left on what the last process set.
      assert viewer.locale == :en
      assert AshQuick.Config.locale() == "en"
      assert AshQuick.Scope.locale(Example.Scope.new()) == "en"
      assert AshQuick.Locale.direction("ar") == "rtl"
      assert AshQuick.Locale.direction("en") == "ltr"
    end
  end

  describe "a tab standing in for somebody" do
    test "is told their language, which the first render could not have known", ctx do
      %{conn: conn, admin: admin, editor: editor} = ctx

      arabic = Ash.update!(editor, %{locale: :ar}, actor: admin)
      token = impersonation_token(conn, admin, arabic)

      # The admin reads English. The dead render is theirs, because it ran
      # before the connect params named the tab, so the pushed event is what
      # corrects it.
      {:ok, view, _html} = live(conn |> log_in(admin) |> impersonating(token), ~p"/products")

      assert_push_event(view, "locale", %{lang: "ar", dir: "rtl"})

      # The page is in the language of the user the tab is acting as, so support
      # sees what the person with the problem sees.
      conn
      |> log_in(admin)
      |> impersonating(token)
      |> visit(~p"/products")
      |> assert_has("label", text: @search_ar)
      |> assert_has("[data-ash-quick-impersonating]")

      # The admin's own other tab is unchanged, so the locale follows the tab,
      # not the login.
      conn
      |> log_in(admin)
      |> visit(~p"/products")
      |> assert_has("label", text: @search_en)
    end

    test "and a tab that is nobody but itself is told the default", ctx do
      %{conn: conn, admin: admin} = ctx

      # Always pushed, even when nothing changed. If it were sent only on
      # change, a tab that just ended an impersonation would stay right-to-left.
      {:ok, view, _html} = live(log_in(conn, admin), ~p"/")

      assert_push_event(view, "locale", %{lang: "en", dir: "ltr"})
    end
  end

  describe "who may set one" do
    test "a language is the reader's own business, unlike their role", ctx do
      %{admin: admin, editor: editor} = ctx

      # Only admins may write `:role` (`Example.Checks.RoleIsAdminOnly`).
      # `:locale` is not read-only. Both are on the same action, so this shows
      # read-only is per field, not per form.
      read_only =
        User
        |> AshQuick.ReadOnlyFields.Info.read_only_fields(:update)
        |> Enum.map(& &1.field)

      assert :role in read_only
      refute :locale in read_only

      assert Ash.update!(editor, %{locale: :ar}, actor: admin).locale == :ar
    end
  end

  defp impersonation_token(conn, real_actor, target) do
    target_tab = new_tab()

    {:ok, _target_view, _html} =
      live(conn |> log_in(target) |> in_tab(target_tab), ~p"/products")

    {:ok, console, _html} = live(log_in(conn, real_actor), ~p"/browser_sessions")

    console
    |> element("#session-#{target_tab["id"]} button", "Open as them")
    |> render_click()

    assert_push_event(console, "impersonate", %{token: token})
    token
  end
end
