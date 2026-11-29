defmodule AshQuick.Check.ErrorReporting do
  @moduledoc false
  # Checks that unexplained errors are reported somewhere.
  #
  # `AshQuick.LiveView.ActionErrors` shows a generic message and hands the error
  # to Tower. Tower's default reporter only keeps the last 50 events in memory,
  # so a host that never configured Tower loses those errors.
  #
  # `reporters: []` is not flagged: hosts set it on purpose in test.

  alias AshQuick.Check.Finding

  @default [Tower.EphemeralReporter]

  def run(@default), do: {[finding()], []}
  def run(_reporters), do: {[], []}

  defp finding do
    %Finding{
      check: :unconfigured_error_reporter,
      subject: :tower,
      message: """
      Tower's `:reporters` is #{inspect(@default)}, its default.

      AshQuick reports every error a page could not explain through Tower, \
      and shows the person a generic sentence instead. The default reporter \
      keeps the last 50 of those in this node's memory and sends them \
      nowhere, so each one is gone at the next restart and nobody hears of \
      it.

      Name a reporter that delivers them — see \
      https://hexdocs.pm/tower/Tower.html#module-reporters:

          config :tower, reporters: [TowerSentry]

      This is the configuration of the environment the check ran in; \
      `reporters: []` there is read as a decision and is not reported.
      """
    }
  end

  # `mix ash_quick.check` does not start applications, so `:tower` may not be
  # loaded. Until it is, `get_env/2` returns `nil` instead of the default, which
  # would look configured.
  def configured_reporters do
    _loaded_or_already = Application.load(:tower)
    Application.get_env(:tower, :reporters)
  end
end
