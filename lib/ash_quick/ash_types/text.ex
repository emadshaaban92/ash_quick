defmodule AshQuick.AshTypes.Text do
  @moduledoc """
  An Ash type for long text.

  It is a `:string` with no extra constraints. AshQuick's pages use the type
  to draw it differently:

    * **Forms** draw a `<textarea>` as wide as the form, not a one-line
      text input.
    * **List and details pages** draw it with `text-wrap` and
      `overflow-x-auto`, so long text is readable.

  ## Usage

      attribute :description, AshQuick.AshTypes.Text, public?: true
  """
  use Ash.Type.NewType, subtype_of: :string
end
