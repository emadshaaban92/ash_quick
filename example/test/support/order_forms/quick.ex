defmodule Example.Test.OrderForms.Domain do
  @moduledoc "Holds the orders drawn by a custom create template."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    allow_unregistered? true
  end
end

defmodule Example.Test.OrderForms.Line do
  @moduledoc "One line of an `Example.Test.OrderForms` order."
  use Ash.Resource,
    domain: Example.Test.OrderForms.Domain,
    data_layer: Ash.DataLayer.Ets

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      accept [:product, :quantity]
    end
  end

  attributes do
    uuid_v7_primary_key :id, public?: true
    attribute :product, :string, allow_nil?: false, public?: true
    attribute :quantity, :integer, allow_nil?: false, default: 1, public?: true
  end

  relationships do
    belongs_to :order, Example.Test.OrderForms, public?: true
  end
end

defmodule Example.Test.OrderForms.BuildDefaults do
  @moduledoc """
  Fills `:note` and `:delivery` when a QuickView form opens. The page's
  `prefill_form/2` also fills `:note` on "Order again", and its value wins.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    if AshQuick.form_stage(changeset) == AshQuick.form_build_stage() do
      changeset
      |> Ash.Changeset.force_change_attribute(:note, "From the build stage")
      |> Ash.Changeset.force_change_attribute(:delivery, "standard")
    else
      changeset
    end
  end
end

defmodule Example.Test.OrderForms do
  @moduledoc """
  An order with lines its create manages, drawn by a custom
  `action_create.html.heex`. `:close` is refused by a policy that says why,
  and `:rename` requires a customer, for the page's own events that run an
  action and flash `AshQuick.error_message/2`.

  In ETS rather than Postgres: nothing here is about what lands in a table.
  """
  use Ash.Resource,
    domain: Example.Test.OrderForms.Domain,
    data_layer: Ash.DataLayer.Ets,
    extensions: [AshQuick],
    authorizers: [Ash.Policy.Authorizer]

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept [:customer, :note, :delivery]
      argument :lines, {:array, :map}, allow_nil?: true, default: []
      change manage_relationship(:lines, type: :create)
      change Example.Test.OrderForms.BuildDefaults
    end

    update :rename do
      accept [:customer]
    end

    update :close do
      accept []
      change set_attribute(:closed, true)
    end

    read :index do
      argument :search, :string

      pagination do
        keyset? true
        offset? true
        default_limit 20
        countable :by_default
      end
    end
  end

  policies do
    policy action(:close) do
      forbid_if always()
      error_message "Only a manager may close an order."
    end

    policy always() do
      authorize_if always()
    end
  end

  ash_quick do
    display do
      label :customer
    end

    labels do
      label :customer, "Customer name"
    end

    versioning do
      enabled? false
    end

    audit do
      enabled? false
    end

    bookkeeping do
      inserted_at false
      inserted_by false
      updated_at false
      updated_by false
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :customer, :string, allow_nil?: false, public?: true
    attribute :note, :string, allow_nil?: true, public?: true
    attribute :delivery, :string, allow_nil?: true, public?: true
    attribute :closed, :boolean, allow_nil?: false, default: false, public?: true
  end

  relationships do
    has_many :lines, Example.Test.OrderForms.Line,
      destination_attribute: :order_id,
      public?: true,
      sort: [product: :asc]
  end
end

defmodule Example.Test.OrderFormsLive.Quick do
  @moduledoc """
  A page whose create is drawn by `action_create.html.heex`: two groups of
  the form's fields around a live summary of the lines, and the Cancel
  button. "Order again" opens the create filled from an order through
  `prefill_form/2`. Routed only in the test build.
  """
  use AshQuick.LiveView.QuickView,
    resource: Example.Test.OrderForms,
    list: [fields: [:customer]],
    details: [fields: [:customer, :note, :delivery]],
    form: [widgets: %{delivery: &__MODULE__.delivery_input/1}]

  alias AshQuick.FormState
  alias Example.Test.OrderForms

  @impl true
  def handle_event("order_again", %{"id" => id}, socket) do
    {:noreply,
     socket
     |> assign(:copy_from, id)
     |> push_patch(to: "/test/order_forms/create")}
  end

  def handle_event("rename_blank", %{"id" => id}, socket) do
    run(socket, id, :rename, %{customer: ""})
  end

  def handle_event("close", %{"id" => id}, socket) do
    run(socket, id, :close, %{})
  end

  defp run(socket, id, action, input) do
    OrderForms
    |> Ash.get!(id, authorize?: false)
    |> Ash.Changeset.for_update(action, input, scope: socket.assigns.scope)
    |> Ash.update()
    |> case do
      {:ok, _order} ->
        {:noreply, put_flash(socket, :info, "Done")}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, AshQuick.error_message(error, OrderForms))}
    end
  end

  defp prefill_form(%{assigns: %{copy_from: id}}, _options) when is_binary(id) do
    order = Ash.get!(OrderForms, id, load: [:lines], authorize?: false)

    %{
      customer: order.customer,
      note: "Again: #{order.note}",
      lines: Enum.map(order.lines, &%{product: &1.product, quantity: &1.quantity})
    }
  end

  defp prefill_form(_socket, _options), do: %{}

  defp after_handle_params(socket, _options), do: assign(socket, :copy_from, nil)

  defp adjust_form(%{action: %{name: :create}} = state, _options) do
    rows = state |> FormState.sub_forms([:lines]) |> length()
    FormState.put_help(state, :lines, "Opened with #{rows} lines")
  end

  defp adjust_form(state, _options), do: state

  @doc false
  def delivery_input(assigns) do
    ~H"""
    <input
      type="text"
      id={@phx_field.id}
      name={@phx_field.name}
      value={@phx_field.value}
      data-widget="delivery"
    />
    """
  end

  @doc false
  def summary(form) do
    rows = Map.get(form.forms, :lines, [])
    quantity = rows |> Enum.map(&(AshPhoenix.Form.value(&1, :quantity) || 0)) |> Enum.sum()
    "#{length(rows)} lines, #{quantity} items"
  end
end
