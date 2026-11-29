defmodule AshQuick.LiveView.FormInputs do
  @moduledoc false
  # The HTML attributes of a form's generic input (`FormView.field_input/1`'s
  # last clause), from the field's Ash type and constraints. They are hints for
  # the browser. Ash still casts and validates.
  #
  # Numbers stay `type="text"`. A `type="number"` input empties a value it
  # cannot parse, changes on scroll, and differs between browsers. `inputmode`
  # opens a phone's number pad, unless the field allows a negative value: the
  # pad may have no minus key. `AshQuick.LiveView.FormParams` converts Arabic
  # and Persian digits.
  #
  # Dates and times use the browser's picker. A time with microseconds stays
  # text, because a time input keeps milliseconds at most.

  alias Ash.Type.NewType

  @doc false
  def attrs(%{type: type, constraints: constraints}, value) do
    {base, constraints} = base(type, constraints)
    attrs(base, constraints || [], value)
  end

  # `:integer` or `:fraction` for a number field, `:money` for a `Money`, else
  # nil. `FormParams.normalize_digits/3` uses it.
  @doc false
  def number_kind(%{type: type, constraints: constraints}) do
    case base(type, constraints) do
      {Ash.Type.Integer, _constraints} -> :integer
      {type, _constraints} when type in [Ash.Type.Float, Ash.Type.Decimal] -> :fraction
      {AshMoney.Types.Money, _constraints} -> :money
      _ -> nil
    end
  end

  defp base(type, constraints) do
    if NewType.new_type?(type) do
      {NewType.subtype_of(type), NewType.constraints(type, constraints || [])}
    else
      {type, constraints}
    end
  end

  defp attrs(Ash.Type.Integer, constraints, _value), do: number(constraints, "numeric")

  defp attrs(type, constraints, _value) when type in [Ash.Type.Float, Ash.Type.Decimal],
    do: number(constraints, "decimal")

  defp attrs(Ash.Type.Date, _constraints, _value), do: [type: "date"]

  defp attrs(Ash.Type.Time, constraints, _value) do
    if Keyword.get(constraints, :precision, :second) == :second,
      do: [type: "time", step: "1"],
      else: []
  end

  # `datetime-local` only shows seconds with a `step` under a minute and a value
  # that has them.
  defp attrs(Ash.Type.NaiveDatetime, _constraints, value) do
    [type: "datetime-local", step: "1"] ++ naive_value(value)
  end

  defp attrs(type, constraints, _value) when type in [Ash.Type.String, Ash.Type.CiString],
    do: lengths(constraints)

  defp attrs(_type, _constraints, _value), do: []

  # Digits and a sign are shown left to right on a right-to-left page too. The
  # value is still aligned with the other inputs.
  defp number(constraints, mode) do
    rtl = [dir: "ltr", class: "rtl:text-right"]
    if negative_allowed?(constraints), do: rtl, else: [inputmode: mode] ++ rtl
  end

  defp negative_allowed?(constraints) do
    not (at_least_zero?(constraints[:min]) or at_least_zero?(constraints[:greater_than]))
  end

  defp at_least_zero?(nil), do: false
  defp at_least_zero?(%Decimal{} = bound), do: not Decimal.negative?(bound)
  defp at_least_zero?(bound) when is_number(bound), do: bound >= 0

  defp at_least_zero?(bound) when is_binary(bound) do
    case Decimal.parse(bound) do
      {decimal, ""} -> at_least_zero?(decimal)
      _ -> false
    end
  end

  defp at_least_zero?(_bound), do: false

  defp naive_value(%NaiveDateTime{} = value) do
    [value: value |> NaiveDateTime.truncate(:second) |> NaiveDateTime.to_iso8601()]
  end

  defp naive_value(_value), do: []

  # `minlength` from `min_length`, only where the browser's count is never below
  # Ash's. No `maxlength`: a browser silently cuts a pasted value at its own
  # count of the untrimmed text.
  defp lengths(constraints) do
    if constraints[:min_length] &&
         Ash.Type.String.length_count(constraints) in [:graphemes, :codepoints],
       do: [minlength: constraints[:min_length]],
       else: []
  end
end
