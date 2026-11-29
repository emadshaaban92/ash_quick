defmodule Mix.Tasks.AshQuick.Check do
  @shortdoc "Finds mistakes in how this application uses AshQuick"

  @moduledoc """
  Finds mistakes in how this application uses AshQuick that the compiler
  cannot see: a resource without the extension, a QuickView routed by hand,
  a granted route that no link leads to.

      mix ash_quick.check
      mix ash_quick.check --strict

  Without `--strict` it reports and exits 0. With it, any **defect** makes
  the task fail. Advisory findings never make it fail.

  `AshQuick.Check` lists every check, and says how to accept a finding you
  want to keep.
  """

  use Mix.Task

  alias AshQuick.Check

  # The app must be compiled and configured, but not started: the check needs no
  # database, so it can run in CI.
  @requirements ["app.config"]

  @impl Mix.Task
  def run(argv) do
    {opts, _rest} = OptionParser.parse!(argv, strict: [strict: :boolean])

    report = Check.run(otp_app: Mix.Project.config()[:app])

    Mix.shell().info(Check.format(report))

    if opts[:strict], do: report |> Check.defects() |> fail_on_defects()
  end

  defp fail_on_defects([]), do: :ok

  defp fail_on_defects(defects) do
    Mix.raise("mix ash_quick.check --strict: #{length(defects)} defect(s)")
  end
end
