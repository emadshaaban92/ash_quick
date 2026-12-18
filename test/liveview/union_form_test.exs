defmodule AshQuick.LiveView.UnionFormTest do
  @moduledoc """
  An update form over a union that holds an embed, validated again and again
  as a reader types. Its size and its work stay the same on every keystroke.
  """
  use ExUnit.Case, async: true

  alias AshQuick.LiveView.FormUtils
  alias AshQuick.Test.Bulk.Crate

  defp crate do
    Crate
    |> Ash.Changeset.for_create(:create, %{name: "Crate"})
    |> Ash.create!(authorize?: false)
    |> Ash.Changeset.for_update(:remark, %{mark: %Ash.Union{type: :tag, value: %{text: "a"}}})
    |> Ash.update!(authorize?: false)
  end

  defp form(crate) do
    AshPhoenix.Form.for_update(crate, :remark, FormUtils.build_opts(Crate, :remark, [], nil))
  end

  defp type(form, text) do
    AshPhoenix.Form.validate(form, %{"mark" => %{"_union_type" => "tag", "text" => text}})
  end

  test "a union's sub-form does not grow with each validate" do
    form = crate() |> form() |> type("b")
    size = :erts_debug.size(form)

    typed = Enum.reduce(1..8, form, fn n, form -> type(form, "b#{n}") end)

    assert :erts_debug.size(typed) < size * 2
    assert %{"mark" => %{"text" => "b8"}} = typed.params
  end

  test "a union's updater with no data and no params answers its opts unchanged" do
    opts = FormUtils.build_opts(Crate, :remark, [], nil)[:forms][:mark]

    assert opts[:updater].(opts, nil, nil) == opts
  end
end
