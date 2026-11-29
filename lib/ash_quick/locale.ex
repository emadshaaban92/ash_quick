defmodule AshQuick.Locale do
  @moduledoc """
  The reader's locale, and the direction its text is written in.

  The locale belongs to Gettext. The host sets it from the scope, for the
  process or on its own backend, and `current/0` reads it from the backend
  AshQuick translates with. This module adds the one thing Gettext does not
  say: the direction of the page, for the `dir` attribute.

  AshQuick's CSS uses logical properties, so `dir` is the only switch. Set
  it on `<html>`, and the sidebar, tables and forms follow. So do daisyUI's
  own components. Every arrow or chevron that points in a direction turns
  too (`rtl:rotate-180`).
  """

  # Languages written right to left. Listed by script, so a locale without a
  # translation yet still lays out correctly.
  @rtl ~w(ar arc ckb dv fa he ks ku ps sd ug ur yi)

  @doc """
  The reader's locale: the locale of the host's `:gettext` backend, or
  Gettext's locale for the process when there is no backend.
  """
  def current, do: Gettext.get_locale(AshQuick.Config.gettext() || AshQuick.Gettext)

  @doc """
  `"rtl"` or `"ltr"` for the reader's locale (`current/0`).
  """
  def direction, do: current() |> direction()

  @doc """
  `"rtl"` or `"ltr"` for `locale`. A region suffix is ignored.

      iex> AshQuick.Locale.direction("ar_EG")
      "rtl"

      iex> AshQuick.Locale.direction("en")
      "ltr"
  """
  def direction(locale) when is_binary(locale) do
    case rtl?(locale) do
      true -> "rtl"
      false -> "ltr"
    end
  end

  @doc """
  Whether `locale` is written right-to-left.
  """
  def rtl?(locale) when is_binary(locale) do
    locale |> String.split(["_", "-"]) |> hd() |> String.downcase() |> Kernel.in(@rtl)
  end
end
