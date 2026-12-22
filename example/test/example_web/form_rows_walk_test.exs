defmodule ExampleWeb.FormRowsWalkTest do
  @moduledoc """
  Random walks over every form with sub-forms: Add, ✕, typing and picking,
  as the page offers them (`ExampleWeb.FormWalk`). After each step, a
  reconnect is replayed (a fresh view whose first change is what the page
  held) and must draw what the page held. On an update, a twin that
  reconnects before its save must save what the page saves.

  `ExampleWeb.FormModelTest` checks what a save stores.
  """
  use ExampleWeb.FeatureCase, async: true
  import ExUnitProperties
  # PhoenixTest's `check` would clash with StreamData's `check all`.
  import PhoenixTest, only: []

  import ExUnit.CaptureLog
  import ExampleWeb.FormWalk, only: [page_params: 1, run: 2, strip: 1]

  alias ExampleWeb.FormModel
  alias ExampleWeb.FormWalk

  @form FormWalk.form()

  @pages [
    "/test/shaped_bundles/create",
    "/test/managed_rows/create",
    "/test/managed_nest/create",
    "/test/keyed_rows/create",
    "/test/keyed_items/create",
    "/test/nested_items/create",
    "/test/required_entries/create",
    "/test/picked_rows/create",
    "/test/form_inputs/create",
    "/test/typed_inputs/create?action=with_parts",
    "/test/hidden_address/create",
    "/test/two_file_rows/create",
    "/test/shaped_orders/create"
  ]

  alias Example.Test.KeyedItems
  alias Example.Test.KeyedRows
  alias Example.Test.ManagedNest
  alias Example.Test.ManagedRows
  alias Example.Test.ShapedBundles

  @updates [
    {"shaped_bundles", true, ShapedBundles,
     %{
       items: [
         %{kind: :good, discount: 5},
         %{kind: :device, serial: "SN-B", discount: 9, parts: [%{name: "P1"}, %{name: "P2"}]},
         %{kind: :service, hours: 3, discount: 7}
       ],
       shipping: %{country: "EG"}
     }, [items: []]},
    {"managed_rows", false, ManagedRows,
     %{
       items: [
         %{status: "a", note: "keep", secret: "first"},
         %{status: "b", note: "also", secret: "second"}
       ]
     }, [:items]},
    {"managed_nest", false, ManagedNest,
     %{rows: [%{status: "a", parts: [%{label: "p1"}, %{label: "p2"}]}, %{status: "b"}]},
     [rows: :parts]},
    {"keyed_items", false, KeyedItems,
     %{
       items: [
         %{kind: :good, discount: 5},
         %{kind: :device, serial: "SN-B", discount: 9},
         %{kind: :good, discount: 7}
       ]
     }, []},
    {"keyed_rows", false, KeyedRows,
     %{members: [%{team: "alpha", note: "one"}, %{team: "beta", note: "two"}]}, [:members]}
  ]

  for {name, keyless?, resource, attrs, loads} <- @updates do
    @keyless keyless?
    @resource resource
    @attrs attrs
    @loads loads
    @name name
    property "walk the update of #{name}", %{conn: conn} do
      check all steps <- FormWalk.steps(8), max_runs: 12 do
        first = seed_record(@resource, @attrs)
        second = seed_record(@resource, @attrs)
        findings = walk_update(conn, @name, {first, second}, {@resource, @keyless}, @loads, steps)
        assert findings == [], Enum.join(Enum.uniq(findings), "\n\n")
      end
    end
  end

  defp seed_record(resource, attrs) do
    resource
    |> Ash.Changeset.for_create(:create, Map.put(attrs, :code, unique("W-")), authorize?: false)
    |> Ash.create!(authorize?: false)
  end

  defp walk_update(conn, name, {first, second}, {resource, keyless?}, loads, steps) do
    path = &"/test/#{name}/#{&1.id}/update"
    {:ok, view, _html} = live(conn, path.(first))

    {history, findings} =
      Enum.reduce(steps, {[], []}, fn drawn, {history, findings} ->
        case FormWalk.step(view, drawn) do
          nil ->
            {history, findings}

          step ->
            held = page_params(view)
            history = history ++ [step]

            findings =
              findings ++ recovery_finding(conn, path.(first), held, history, keyless?)

            {history, findings}
        end
      end)

    # The same steps on a twin, then a reconnect, then the save: the twin
    # must save what the page saves with no reconnect.
    {:ok, twin, _html} = live(conn, path.(second))
    Enum.each(history, &run(twin, &1))
    held = page_params(twin)
    {status, _} = recovery(conn, path.(second), held, history, keyless?)
    {:ok, fresh, _html} = live(conn, path.(second))

    capture_log(fn ->
      render_change(fresh, "validate", %{"form" => held, "_target" => ["form", "code"]})
      fresh |> form(@form) |> render_submit()
      view |> form(@form) |> render_submit()
    end)

    saved = state(resource, first, loads)
    twin_saved = state(resource, second, loads)

    if saved == twin_saved or status != :same,
      do: findings,
      else:
        findings ++
          [
            "#{name} save after reconnect differs, after #{inspect(history)}:\n plain #{inspect(saved)}\n twin  #{inspect(twin_saved)}"
          ]
  end

  defp state(resource, record, loads) do
    resource
    |> Ash.get!(record.id, authorize?: false)
    |> Ash.load!(loads, authorize?: false)
    |> FormModel.plain()
    |> Map.drop([:code])
  end

  setup %{conn: conn, admin: admin} do
    {:ok, conn: log_in(conn, admin)}
  end

  for page <- @pages do
    @page page
    property "walk #{page}", %{conn: conn} do
      check all steps <- FormWalk.steps(8), max_runs: 12 do
        findings = walk(conn, @page, steps)
        assert findings == [], Enum.join(Enum.uniq(findings), "\n\n")
      end
    end
  end

  defp walk(conn, path, steps) do
    {:ok, view, _html} = live(conn, path)

    {_, findings} =
      Enum.reduce(steps, {[], []}, fn drawn, {history, findings} ->
        case FormWalk.step(view, drawn) do
          nil ->
            {history, findings}

          step ->
            held = page_params(view)
            history = history ++ [step]

            findings =
              findings ++
                recovery_finding(conn, path, held, history)

            {history, findings}
        end
      end)

    findings
  end

  defp recovery_finding(conn, path, held, history, keyless? \\ false) do
    {_status, findings} = recovery(conn, path, held, history, keyless?)
    findings
  end

  # Two known gaps. A list the page emptied posts nothing, so its stored rows
  # come back. And rows that post no primary key (an embed without one) are
  # matched by position, so after a stored one was removed the rows after it
  # take the stored rows above them. Both are recorded as skipped tests under
  # "after a reconnect" in `nested_form_state_scenario_test.exs`.
  defp recovery(conn, path, held, history, keyless?) do
    {:ok, fresh, _html} = live(conn, path)

    capture_log(fn ->
      render_change(fresh, "validate", %{"form" => held, "_target" => ["form", "code"]})
    end)

    got = strip(page_params(fresh))
    held = strip(held)
    removed? = Enum.any?(history, &match?({:remove, _}, &1))

    cond do
      keyless? and removed? ->
        {:known, []}

      got == held ->
        {:same, []}

      drop_emptied(got, held) == held ->
        {:known, []}

      true ->
        {:finding,
         [
           "#{path} recovery after #{inspect(history)}:\n held #{inspect(held)}\n got  #{inspect(got)}"
         ]}
    end
  end

  defp drop_emptied(got, held) when is_map(got) and is_map(held) do
    got
    |> Enum.reject(fn {k, v} -> is_map(v) and not Map.has_key?(held, k) end)
    |> Map.new(fn {k, v} -> {k, drop_emptied(v, Map.get(held, k))} end)
  end

  defp drop_emptied(got, _held), do: got
end
