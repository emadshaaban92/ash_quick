defmodule AshQuick.LiveView.SubForms do
  @moduledoc false
  # A single sub-form posted as text (`""`) is left out, because AshPhoenix
  # raises on it.

  @doc false
  def validate(form, params, opts \\ []) do
    AshPhoenix.Form.validate(form, mapped(params, form_keys(form)), opts)
  end

  defp form_keys(%Phoenix.HTML.Form{source: source}), do: source.form_keys
  defp form_keys(form), do: form.form_keys

  defp mapped(params, form_keys) when is_map(params) and not is_struct(params) do
    Enum.reduce(form_keys, params, fn {key, opts}, params ->
      name = to_string(opts[:as] || key)
      mapped_under(params, name, opts[:type], opts[:forms] || [])
    end)
  end

  defp mapped(params, _form_keys), do: params

  defp mapped_under(params, name, type, form_keys) do
    case {type, Map.get(params, name)} do
      {:list, %{} = rows} when not is_struct(rows) ->
        Map.put(params, name, Map.new(rows, fn {at, row} -> {at, mapped(row, form_keys)} end))

      {:list, _rows} ->
        params

      {_single, text} when is_binary(text) ->
        Map.delete(params, name)

      {_single, %{} = row} when not is_struct(row) ->
        Map.put(params, name, mapped(row, form_keys))

      _other ->
        params
    end
  end
end
