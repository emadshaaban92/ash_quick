defmodule AshQuick.Labels.Catalogue do
  @moduledoc false
  # Which `ash_quick` messages a backend's locale translates, as `{msgctxt,
  # msgid}` pairs (`msgctxt` is `nil` for an entry without context).
  #
  # Gettext cannot be asked whether a message exists without calling
  # `handle_missing_translation/5` when it does not. This lets a label be looked
  # up once, without reporting the other variant as missing.
  #
  # Read from the backend's `ash_quick.po`, once per backend version and locale.
  # An entry with an empty `msgstr` is not translated. `:unknown` when the file
  # cannot be read.

  @doc """
  The translated `{msgctxt, msgid}` pairs of `locale` in `backend`'s
  `ash_quick` domain, or `:unknown`.
  """
  def translated(backend, locale) do
    key = {__MODULE__, backend, locale}
    md5 = backend.module_info(:md5)

    case :persistent_term.get(key, nil) do
      {^md5, translated} ->
        translated

      _stale_or_none ->
        translated = read(backend, locale)
        :persistent_term.put(key, {md5, translated})
        translated
    end
  end

  defp read(backend, locale) do
    case po_file(backend, locale) do
      nil -> :unknown
      path -> read_file(path)
    end
  rescue
    _unreadable -> :unknown
  end

  @doc """
  The translated `{msgctxt, msgid}` pairs of the `.po` file at `path`.
  Raises when it cannot be read.
  """
  def read_file(path) do
    path
    |> Expo.PO.parse_file!()
    |> Map.fetch!(:messages)
    |> Enum.flat_map(&translated_key/1)
    |> MapSet.new()
  end

  defp translated_key(%Expo.Message.Singular{msgctxt: msgctxt, msgid: msgid, msgstr: msgstr}) do
    if IO.iodata_to_binary(msgstr) == "",
      do: [],
      else: [{msgctxt && IO.iodata_to_binary(msgctxt), IO.iodata_to_binary(msgid)}]
  end

  defp translated_key(_plural), do: []

  # The backend's `priv`: inside its application in a release, or relative to
  # the project at compile time.
  defp po_file(backend, locale) do
    priv = backend.__gettext__(:priv)

    [app_priv(backend.__gettext__(:otp_app), priv), priv]
    |> Enum.reject(&is_nil/1)
    |> Enum.map(&Path.join([&1, locale, "LC_MESSAGES", "ash_quick.po"]))
    |> Enum.find(&File.regular?/1)
  end

  defp app_priv(otp_app, priv) do
    Application.app_dir(otp_app, priv)
  rescue
    ArgumentError -> nil
  end
end
