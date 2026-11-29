defmodule AshQuick.Check.Finding do
  @moduledoc """
  One problem that `mix ash_quick.check` found.

  `check` names the check that found it. `subject` is what it is about: a
  resource module, or the path that is broken. Together they identify the
  finding. A host exempts a known and accepted finding by its `subject`,
  under its `check`.

  `message` is all a reader gets. So it says what will fail and how to fix
  it, and does not repeat the check's name.

  `severity` is what `--strict` looks at:

    * `:defect` — something is broken. For example, a control leads to a
      route that does not exist, a page raises on the first link it builds,
      or a resource's updates arrive on another resource's topic. This
      fails the build.
    * `:advisory` — nothing is broken, but the app has not finished
      adopting something. It is reported on every run and never fails the
      build.
  """

  @type severity :: :defect | :advisory
  @type t :: %__MODULE__{
          check: atom(),
          subject: term(),
          message: String.t(),
          severity: severity()
        }

  @enforce_keys [:check, :subject, :message]
  defstruct [:check, :subject, :message, severity: :defect]
end
