defmodule ExampleWeb.MenuReplySizeScenarioTest do
  @moduledoc """
  What the list sends back when a menu is opened: that menu's entries, and
  not the table's rows. On `/products`, with 5 rows and with 30, for a cell's
  filter menu and for a row's actions menu.
  """
  use ExampleWeb.FeatureCase, async: true

  # A reply that carried the rows would differ by many times this between 5
  # rows and 30. Ids and names are as long on both pages, so the replies
  # differ only in the digits of a row count.
  @margin 200

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  describe "the reply to opening a cell's filter menu" do
    test "does not grow with the rows on the page", %{conn: conn, admin: admin} do
      few = cell_menu_replies(conn, admin, 5)
      many = cell_menu_replies(conn, admin, 30)

      assert_same_size(few, many)
    end
  end

  describe "the reply to opening a row's actions menu" do
    test "does not grow with the rows on the page", %{conn: conn, admin: admin} do
      few = row_menu_replies(conn, admin, 5)
      many = row_menu_replies(conn, admin, 30)

      assert_same_size(few, many)
    end
  end

  # The first open draws a menu's entries, and the second also takes the
  # first menu's entries away.
  defp cell_menu_replies(conn, admin, count) do
    {view, [first, second | _]} = products(conn, admin, count)

    for record <- [first, second] do
      reply_size(view, fn ->
        view
        |> element("##{record.id}-cell-filter-name [data-menu-trigger]")
        |> render_click()
      end)
    end
  end

  defp row_menu_replies(conn, admin, count) do
    {view, [first, second | _]} = products(conn, admin, count)

    for record <- [first, second] do
      reply_size(view, fn ->
        view
        |> element("##{record.id}-row-actions-dropdown [data-menu-trigger]")
        |> render_click()
      end)
    end
  end

  defp assert_same_size(few, many) do
    for {few, many} <- Enum.zip(few, many) do
      assert_in_delta few, many, @margin
    end
  end

  # Every name is as long as the others, so two pages differ only in how many
  # rows they hold.
  defp products(conn, admin, count) do
    prefix = unique("Size ")

    records =
      for n <- 1..count do
        product(actor: admin, name: "#{prefix}#{String.pad_leading("#{n}", 2, "0")}")
      end

    filter =
      encode_filter([%{"field_name" => "name", "operator" => "starts_with", "value" => prefix}])

    {:ok, view, _html} = live(conn, "/products?custom_filter=#{filter}&sort=name&limit=50")

    for record <- records, do: assert(has_element?(view, "##{record.id}"))

    {view, records}
  end

  defp encode_filter(rows) do
    %{"operator" => "and", "children" => rows}
    |> JSON.encode!()
    |> :base64.encode()
    |> URI.encode_www_form()
  end

  # The bytes of the one reply the server sends to what `fun` does, as the
  # browser would get them. The test's client is traced, because the test's
  # own view of the page is the whole page.
  defp reply_size(view, fun) do
    {_ref, _topic, proxy} = view.proxy
    :erlang.trace(proxy, true, [:receive])
    fun.()
    :erlang.trace(proxy, false, [:receive])

    assert [size] = replies(proxy)
    size
  end

  defp replies(proxy) do
    receive do
      {:trace, ^proxy, :receive, %Phoenix.Socket.Reply{payload: payload}} ->
        [byte_size(Jason.encode!(payload)) | replies(proxy)]

      {:trace, ^proxy, :receive, _other} ->
        replies(proxy)
    after
      0 -> []
    end
  end
end
