defmodule AshQuick.LiveView.Digits do
  @moduledoc false
  # Converts a number typed with Arabic or Persian digits and separators to
  # ASCII: `١٢٣` and `۱۲۳` to digits, `٫` to `.`, `٬` dropped, and `،` to `,`.

  @doc "`value` with its Arabic and Persian digits and separators as ASCII."
  def normalize(value) when is_binary(value) do
    value
    |> String.replace(~r/[\x{0660}-\x{0669}]/u, &digit(&1, 0x0660))
    |> String.replace(~r/[\x{06F0}-\x{06F9}]/u, &digit(&1, 0x06F0))
    |> String.replace("٫", ".")
    |> String.replace("٬", "")
    |> String.replace("،", ",")
  end

  defp digit(<<codepoint::utf8>>, zero), do: Integer.to_string(codepoint - zero)
end
