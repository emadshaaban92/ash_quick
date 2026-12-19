defmodule ExampleWeb.OrderFormsScenarioTest do
  @moduledoc """
  `Example.Test.OrderFormsLive.Quick` at `/test/order_forms` draws its create
  in `action_create.html.heex` from AshQuick's public form parts: two groups
  of fields around a summary of the lines, and the Cancel button. "Order
  again" fills the form through `prefill_form/2`. The page's own events run
  actions and flash `AshQuick.error_message/2`.
  """
  use ExampleWeb.FeatureCase, async: true

  require Ash.Query

  alias Example.Test.OrderForms

  @modal "#ash-quick-action-modal"

  defp order!(attrs) do
    OrderForms
    |> Ash.Changeset.for_create(:create, attrs)
    |> Ash.create!(authorize?: false)
  end

  defp saved(customer) do
    OrderForms
    |> Ash.Query.filter(customer == ^customer)
    |> Ash.Query.load(:lines)
    |> Ash.read_one!(authorize?: false)
  end

  defp lines(order), do: Enum.map(order.lines, &{&1.product, &1.quantity})

  test "two field groups make one form, with rows added after it opened", ctx do
    %{conn: conn, admin: admin} = ctx
    customer = unique("Ada ")

    {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/test/order_forms/create")

    assert has_element?(view, ~s(#{@modal} #order-form [name="form[customer]"]))
    assert has_element?(view, "#order-form section h3", "Delivery")
    assert has_element?(view, ~s(#order-form [data-widget=delivery][name="form[delivery]"]))
    assert has_element?(view, "#order-summary", "0 lines, 0 items")

    # The customer is in the first group, the note and delivery in the second.
    html = render(view)

    {first, second} =
      :binary.match(html, "order-summary") |> then(&String.split_at(html, elem(&1, 0)))

    assert first =~ ~s(name="form[customer]")
    refute first =~ ~s(name="form[note]")
    assert second =~ ~s(name="form[note]")
    refute second =~ ~s(name="form[customer]")

    view |> element(~s(#order-form button[phx-value-path="form[lines]"])) |> render_click()
    view |> element(~s(#order-form button[phx-value-path="form[lines]"])) |> render_click()

    view
    |> form("#order-form",
      form: %{
        customer: customer,
        note: "Ring twice",
        delivery: "express",
        lines: %{
          "0" => %{product: "Tent", quantity: "2"},
          "1" => %{product: "Stove", quantity: "1"}
        }
      }
    )
    |> render_change()

    assert has_element?(view, "#order-summary", "2 lines, 3 items")

    view |> form("#order-form") |> render_submit()

    order = saved(customer)
    assert order.note == "Ring twice"
    assert order.delivery == "express"
    assert lines(order) == [{"Stove", 1}, {"Tent", 2}]
  end

  test "a field name the action does not take raises" do
    form = AshPhoenix.Form.for_create(OrderForms, :create)

    assert_raise ArgumentError, ~r/:shipping in only:.*no such field/, fn ->
      render_component(&AshQuick.Components.form_fields/1,
        form: form,
        state: nil,
        scope: nil,
        only: [:customer, :shipping]
      )
    end
  end

  test "Cancel goes back to the page under the modal", ctx do
    %{conn: conn, admin: admin} = ctx

    {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/test/order_forms")
    view |> element("button", "Create") |> render_click()

    assert_patch(view, "/test/order_forms/create")

    assert view
           |> element(~s(#order-form button[type=button]), "Cancel")
           |> render() =~ "/test/order_forms"

    view |> element(~s(#order-form button[type=button]), "Cancel") |> render_click()
    assert_patch(view, "/test/order_forms")
  end

  # A QuickView always has a page under its forms: the list it was compiled
  # against. So the button is drawn with no background on its own.
  test "Cancel draws nothing with no page under the form" do
    html = render_component(&AshQuick.Components.cancel_button/1, background: nil)
    refute html =~ "Cancel"
  end

  test "Order again opens with the order's rows, and saves exactly the rows shown", ctx do
    %{conn: conn, admin: admin} = ctx
    customer = unique("Grace ")

    old =
      order!(%{
        customer: customer,
        note: "Leave at the door",
        lines: [%{product: "Lamp", quantity: 1}, %{product: "Rope", quantity: 3}]
      })

    {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/test/order_forms")
    render_hook(view, "order_again", %{"id" => old.id})
    assert_patch(view, "/test/order_forms/create")

    assert has_element?(view, ~s(#order-form [name="form[customer]"][value="#{customer}"]))
    assert has_element?(view, ~s(#order-form [name="form[lines][0][product]"][value="Lamp"]))
    assert has_element?(view, ~s(#order-form [name="form[lines][1][product]"][value="Rope"]))
    assert has_element?(view, "#order-summary", "2 lines, 4 items")

    # `prefill_form/2` wins over the build-stage change for the note. The
    # change still fills the delivery the callback leaves out.
    assert has_element?(
             view,
             ~s(#order-form [name="form[note]"][value="Again: Leave at the door"])
           )

    assert has_element?(view, ~s(#order-form [name="form[delivery]"][value="standard"]))

    # `adjust_form/2` saw the rows.
    assert has_element?(view, "#order-form", "Opened with 2 lines")

    refute has_element?(view, "#order-form p.text-error")

    view
    |> element(~s(#order-form button[phx-click="remove-form"][phx-value-path="form[lines][0]"]))
    |> render_click()

    view |> element(~s(#order-form button[phx-value-path="form[lines]"])) |> render_click()

    assert has_element?(view, ~s(#order-form [name="form[lines][0][product]"][value="Rope"]))

    view
    |> form("#order-form",
      form: %{
        lines: %{
          "0" => %{product: "Rope", quantity: "3"},
          "1" => %{product: "Torch", quantity: "2"}
        }
      }
    )
    |> render_change()

    assert has_element?(view, "#order-summary", "2 lines, 5 items")

    view |> form("#order-form") |> render_submit()

    copies =
      OrderForms
      |> Ash.Query.filter(customer == ^customer)
      |> Ash.Query.load(:lines)
      |> Ash.read!(authorize?: false)

    assert [copy] = Enum.reject(copies, &(&1.id == old.id))
    assert lines(copy) == [{"Rope", 3}, {"Torch", 2}]
    assert copy.note == "Again: Leave at the door"
    assert copy.delivery == "standard"

    # The next create opens empty: `after_handle_params/2` let the copy go.
    render_patch(view, ~p"/test/order_forms/create")
    assert has_element?(view, ~s(#order-form [name="form[customer]"]))
    refute has_element?(view, ~s(#order-form [name="form[lines][0][product]"]))
    refute has_element?(view, ~s(#order-form [name="form[customer]"][value="#{customer}"]))
  end

  test "the page's own events flash the action's error", ctx do
    %{conn: conn, admin: admin} = ctx
    order = order!(%{customer: unique("Lin ")})

    {:ok, view, _html} = conn |> log_in(admin) |> live(~p"/test/order_forms")

    render_hook(view, "rename_blank", %{"id" => order.id})
    assert render(view) =~ "Customer name: is required"

    render_hook(view, "close", %{"id" => order.id})
    assert render(view) =~ "Only a manager may close an order."
  end
end
