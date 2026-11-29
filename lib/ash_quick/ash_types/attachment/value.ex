defmodule AshQuick.AshTypes.Attachment.Value do
  @moduledoc """
  The value an `AshQuick.AshTypes.Attachment` field holds at runtime.

  It holds only what storage needs. Display data such as alt text or a
  featured flag belongs on an embed that wraps the attachment, not here.

  `original_filename` and `byte_size` may be missing. They are set when the
  upload gives them, as the browser reported them, and are `nil` for seeded
  data or for callers that do not set them. The server does not verify
  `byte_size`.
  """

  @derive Jason.Encoder
  defstruct [:key, :file_type, :original_filename, :byte_size]

  @type file_type :: :image | :video | :document

  @type t :: %__MODULE__{
          key: String.t(),
          file_type: file_type() | nil,
          original_filename: String.t() | nil,
          byte_size: non_neg_integer() | nil
        }

  @doc "What the attachment is called on a page: the name it was uploaded with, or its key's."
  def display_name(%__MODULE__{original_filename: name}) when is_binary(name) and name != "",
    do: name

  def display_name(%__MODULE__{key: key}), do: Path.basename(key)
end
