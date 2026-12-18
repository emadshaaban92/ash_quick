defmodule AshQuick.LiveView.RowKeysTest do
  @moduledoc """
  A QuickView refuses to compile a form that edits stored rows of a related
  resource whose primary key is not all public. Such a row cannot post its
  key, so it would be matched to its record by its place, or, for a single
  record, replaced by a new one.
  """
  use ExUnit.Case, async: true

  alias AshQuick.LiveView.QuickView.Options
  alias AshQuick.Test.RowKeys

  defp options(resource) do
    Options.new(__MODULE__.SomeQuickView, resource, resource: resource)
  end

  defp refusal(resource) do
    Exception.message(assert_raise(ArgumentError, fn -> options(resource) end))
  end

  test "rows keyed by the parent's private id are refused" do
    message = refusal(RowKeys.Seats)

    assert message =~ "SomeQuickView's forms would edit stored rows"

    assert message =~
             "AshQuick.Test.RowKeys.Seats.seats edits AshQuick.Test.RowKeys.Seat, " <>
               "whose key field :seats_id is not public"

    assert message =~ "so drop `public?: false`"
  end

  test "rows under a row are walked too" do
    message = refusal(RowKeys.Nest)

    assert message =~
             "AshQuick.Test.RowKeys.Row.parts edits AshQuick.Test.RowKeys.Part, " <>
               "whose key field :id is not public"

    refute message =~ "RowKeys.Nest.rows"
  end

  test "a single related record with a private key is refused" do
    message = refusal(RowKeys.Desk)

    assert message =~
             "AshQuick.Test.RowKeys.Desk.lamp edits AshQuick.Test.RowKeys.Lamp, " <>
               "whose key field :id is not public"

    assert message =~ "replaced by a new one on save"
  end

  test "a create form and rows that are only added compile" do
    assert %Options{} = options(RowKeys.AddedSeats)
  end

  test "rows under a new row compile when a stored row only adds them" do
    assert %Options{} = options(RowKeys.Shelf)
  end

  test "rows whose composite key is all public compile" do
    assert %Options{} = options(RowKeys.Team)
  end
end
