defmodule AshQuick.AshTypes.Attachment do
  @moduledoc """
  An Ash type for an uploaded file (an image, a video or a document). It is
  stored as a storage `key` with its media class and other metadata.

  The rules for a field are Ash type constraints, which AshQuick's upload
  code reads:

    * `:visibility` (`:public` or `:private`, required) — sets the key
      prefix (`public/...` or `private/...`). The bucket policy uses the
      prefix to allow or deny anonymous access. See `AshQuick.Storage` for
      the bucket policy the host app must provide.
    * `:accepts` (a list of `:image`, `:video` and `:document`, required) —
      the media classes this field allows. `:document` is PDF.
    * `:max_size_mb` (a positive integer, default 50) — the size limit of
      one file.

  The value at runtime is an `AshQuick.AshTypes.Attachment.Value`. A field
  holds one attachment, or several with `{:array, :attachment}`.

  ## Wrapping it in an embed for more data

  The value struct holds only what storage needs. To keep more for each
  attachment (alt text, a featured flag, a caption), wrap this type in an
  embedded resource and put the extra attributes there:

      defmodule MyApp.ProductImage do
        use Ash.Resource, data_layer: :embedded

        attributes do
          attribute :attachment, AshQuick.AshTypes.Attachment,
            allow_nil?: false,
            public?: true,
            constraints: [visibility: :public, accepts: [:image], max_size_mb: 10]

          attribute :alt, :string, public?: true
          attribute :featured, :boolean, default: false, public?: true
        end
      end

  A form handles both shapes:

    1. A field whose type is `:attachment` (or `{:array, :attachment}`).
       The constraints are read from the field itself.
    2. A field whose type is an embedded resource (or a list of them) that
       has an `:attachment` attribute. The upload goes through the embed's
       sub-form, and the constraints are read from the wrapped attribute.

  Use `:attachment` directly when the resource keeps nothing more for each
  attachment. Wrap it in an embed when it does.

  ## Notes

    * `:accepts` is a media class, not a format.
      `AshQuick.LiveView.AttachmentUpload` lists the extensions of each
      class. `:image` leaves out HEIC on purpose: not every browser shows
      it, and AshQuick does not convert files.
    * The check is by extension. The name of a picked file must end in one
      of the field's extensions. The server checks this before the upload
      is signed or stored. The object is stored with the type the
      extension stands for, whatever type the browser declared. Renaming a
      file gets past this check. Checking the content is the host's job,
      in the lifecycle callbacks of `AshQuick.Storage`: AshQuick gives the
      host the key the bytes will be stored at, and serves only what the
      host calls `:ready`.
  """

  use Ash.Type

  alias AshQuick.AshTypes.Attachment.Value

  @impl Ash.Type
  def storage_type(_), do: :map

  @impl Ash.Type
  def constraints do
    [
      visibility: [
        type: {:in, [:public, :private]},
        required: true,
        doc: """
        :public  — uploaded under `public/...`. Readable by anyone via the
                   bucket policy; rendered as a deterministic HTTPS URL.
        :private — uploaded under `private/...`. Bucket policy does not
                   grant anonymous access; rendered as a short-lived
                   signed URL (a presigned GET on S3).
        """
      ],
      accepts: [
        type: {:list, {:in, [:image, :video, :document]}},
        required: true,
        doc: "Allowed media classes for this attachment field. At least one."
      ],
      max_size_mb: [
        type: :pos_integer,
        default: 50,
        doc: "Hard limit per uploaded file in megabytes. Defaults to 50."
      ]
    ]
  end

  @impl Ash.Type
  def cast_input(nil, _constraints), do: {:ok, nil}
  def cast_input("", _constraints), do: {:ok, nil}
  def cast_input(%Value{} = value, _constraints), do: {:ok, value}

  def cast_input(map, _constraints) when is_map(map) do
    to_value(map)
  end

  def cast_input(json, constraints) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, map} when is_map(map) -> cast_input(map, constraints)
      _ -> :error
    end
  end

  def cast_input(_, _constraints), do: :error

  @impl Ash.Type
  def cast_stored(nil, _constraints), do: {:ok, nil}
  def cast_stored(%Value{} = value, _constraints), do: {:ok, value}

  def cast_stored(map, _constraints) when is_map(map) do
    to_value(map)
  end

  def cast_stored(_, _constraints), do: :error

  @impl Ash.Type
  def dump_to_native(nil, _constraints), do: {:ok, nil}

  def dump_to_native(%Value{} = value, _constraints) do
    {:ok, Map.from_struct(value)}
  end

  def dump_to_native(_, _constraints), do: :error

  @impl Ash.Type
  def apply_constraints(nil, _constraints), do: {:ok, nil}

  def apply_constraints(%Value{} = value, constraints) do
    visibility = Keyword.fetch!(constraints, :visibility)
    accepts = Keyword.fetch!(constraints, :accepts)

    []
    |> validate_key_prefix(value, visibility)
    |> validate_file_type(value, accepts)
    |> case do
      [] -> {:ok, value}
      errors -> {:error, errors}
    end
  end

  defp validate_key_prefix(errors, %Value{key: key}, visibility) do
    expected_prefix = "#{visibility}/"

    if is_binary(key) and String.starts_with?(key, expected_prefix) do
      errors
    else
      [[field: :key, message: "must start with `#{expected_prefix}`"] | errors]
    end
  end

  defp validate_file_type(errors, %Value{file_type: nil}, _accepts), do: errors

  defp validate_file_type(errors, %Value{file_type: file_type}, accepts) do
    if file_type in accepts do
      errors
    else
      [
        [
          field: :file_type,
          message: "`#{inspect(file_type)}` is not in accepted classes #{inspect(accepts)}"
        ]
        | errors
      ]
    end
  end

  defp to_value(map) do
    key = Map.get(map, :key) || Map.get(map, "key")

    if is_binary(key) and key != "" do
      {:ok,
       %Value{
         key: key,
         file_type: cast_file_type(Map.get(map, :file_type) || Map.get(map, "file_type")),
         original_filename: Map.get(map, :original_filename) || Map.get(map, "original_filename"),
         byte_size: cast_byte_size(Map.get(map, :byte_size) || Map.get(map, "byte_size"))
       }}
    else
      :error
    end
  end

  defp cast_file_type(nil), do: nil
  defp cast_file_type(:image), do: :image
  defp cast_file_type(:video), do: :video
  defp cast_file_type(:document), do: :document
  defp cast_file_type("image"), do: :image
  defp cast_file_type("video"), do: :video
  defp cast_file_type("document"), do: :document
  defp cast_file_type(_), do: nil

  defp cast_byte_size(nil), do: nil
  defp cast_byte_size(n) when is_integer(n) and n >= 0, do: n
  defp cast_byte_size(_), do: nil
end
