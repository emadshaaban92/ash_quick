defmodule AshQuick.LiveView.AttachmentUpload do
  @moduledoc ~S"""
  Signs, names and checks one attachment upload. A custom upload widget
  calls these functions to work in an AshQuick form as the built-in inputs
  do.

  The form of an `AshQuick.AshTypes.Attachment` field allows an upload named
  `"#{phx_field.name}_upload"`, and does the rest itself. A widget that
  allows its own upload, or signs its own entries, uses these:

    * `presign_attachment_upload/3` is the `:external` function for
      `Phoenix.LiveView.allow_upload/3`, when the storage module takes
      uploads from the browser. It refuses a name the field does not
      accept, tells the host about the object, and records the object's
      key as one this page created. The form then accepts that key in a
      post.
    * `upload_error_message/1` gives the text for any error
      `Phoenix.Component.upload_errors/2` returns.
    * `safe_filename/1` makes a safe key segment from a file name. Every
      key built from a name the browser sent must use it.

  Each takes the field's own constraints: the `constraints` of an
  attachment field, or the `:items` of an array field.
  """
  require Logger
  use Gettext, backend: AshQuick.Gettext
  alias AshQuick.LiveView.AttachmentKeys
  alias AshQuick.LiveView.Utils
  alias AshQuick.Storage

  @doc false
  def attachment_constraints(%{type: AshQuick.AshTypes.Attachment, constraints: c}), do: c || []

  def attachment_constraints(%{type: {:array, AshQuick.AshTypes.Attachment}, constraints: c}) do
    (c || []) |> Keyword.get(:items, [])
  end

  @default_max_size_mb 50

  @doc false
  def attachment_max_bytes(constraints),
    do: Keyword.get(constraints, :max_size_mb, @default_max_size_mb) * 1024 * 1024

  # The extensions each media class accepts, with the type the object is stored
  # and served as. The type comes from here, not from the browser.
  @attachment_media_types %{
    image: [
      {".jpg", "image/jpeg"},
      {".jpeg", "image/jpeg"},
      {".png", "image/png"},
      {".webp", "image/webp"}
    ],
    video: [{".mp4", "video/mp4"}, {".mov", "video/quicktime"}, {".webm", "video/webm"}],
    document: [{".pdf", "application/pdf"}]
  }

  defp attachment_media_types(accepts) do
    Enum.flat_map(accepts, &Map.get(@attachment_media_types, &1, []))
  end

  @doc false
  def attachment_accept_extensions(accepts) do
    accepts |> attachment_media_types() |> Enum.map(&elem(&1, 0))
  end

  # `allow_upload/3`'s `accept:` is not enough: LiveView passes an entry when
  # its declared type or its name matches, and the browser sets both. The key is
  # built from the name, so the name is checked. This runs on the server before
  # the entry is presigned.
  @doc false
  def validate_attachment_entry(entry, constraints) do
    if accepted_media_type(entry, constraints), do: :ok, else: {:error, :not_accepted}
  end

  # The media type for an entry whose name the field accepts, or `nil`.
  @doc false
  def accepted_media_type(entry, constraints) do
    ext = entry.client_name |> safe_filename() |> Path.extname()

    constraints
    |> Keyword.get(:accepts, [])
    |> attachment_media_types()
    |> List.keyfind(ext, 0, {ext, nil})
    |> elem(1)
  end

  @doc """
  Says where the browser writes one upload entry. It asks the storage
  module's `c:AshQuick.Storage.upload_target/2` for a target for the write
  key. It is called only when the storage module takes uploads from the
  browser.

  ## Two keys

  The key the record will store is the **serving** key, built from the
  field's `:visibility`. `AshQuick.Storage.object_arriving/2` decides where
  the bytes really go. A host that first holds objects somewhere else
  returns a different key, and the target is asked for that one. The form's
  save builds the serving key again from the same entry, so the record
  never holds the key the bytes waited at.

  Both keys go back to the browser: `key` is where to write, and
  `serving_key` is the name every page will draw the object under. So a
  client that wants to mark an object it just picked has the serving key,
  and does not have to work it out. `AshQuick.Components.attachment_img/1`
  marks its placeholder with it.

  The host is told about the object here, at presign, not at submit. With
  `auto_upload: true` the bytes arrive as soon as a file is picked. If the
  host were told only on save, it would never hear of the objects of a form
  that is abandoned.

  ## Keys the page created

  The serving key is also recorded on the socket as a key this page
  created, for the top-level field the entry's upload is named after
  (`"form[field]_upload"`, or a sub-form's upload under that field).
  AshQuick's own save and progress code records it again, for the same
  field, when it consumes the entry. The record made here covers the time
  before that (a post that names the key before the save), and a host that
  consumes the entry itself.

  A form accepts only attachment keys it issued:

    * A key counts in the field it was uploaded for, and in no other field
      the action takes as input. The upload checked the file against that
      field's types and size.
    * A field the action does not take (one that a change puts the upload
      into) accepts a key wherever it was uploaded. So a change that builds
      an attachment from an argument that is not an attachment (a string,
      a map) makes that field trust any key the page created.
    * The rule works by top-level field. Under a sub-form, a key can still
      move between attachment fields under the same top-level field (from
      a row's scan to a row's photo).
    * A host that signs its own uploads without this function, or under an
      upload not named after a form field, has its keys dropped from the
      post.

  The field's `:accepts` and `:max_size_mb` are recorded with the key,
  because they cannot be found later: a key does not say which type
  constraint it was made under.

  ## What is refused, and what the target is told

  An entry whose name does not end in one of the field's extensions never
  gets here from a form, because the upload's `:validator` refuses it
  first. If this function is called with such an entry anyway, it refuses
  it before any key is opened or signed.

  The target is told the type the name's extension stands for, and the
  entry's declared size (`:content_type`, `:content_length`). It is never
  told the type the browser declared. `max_file_size` on `allow_upload/3`
  only limits what the browser offers at preflight. So a target that does
  not bind the length lets anyone who has it store an object of any size,
  and a target that does not bind the type lets them store it as any type.
  """
  def presign_attachment_upload(entry, socket, constraints) do
    case accepted_media_type(entry, constraints) do
      nil -> {:error, %{error: "not_accepted"}, socket}
      media_type -> presign_accepted_upload(entry, socket, constraints, media_type)
    end
  end

  defp presign_accepted_upload(entry, socket, constraints, media_type) do
    serving_key = build_attachment_key(entry, socket, Keyword.fetch!(constraints, :visibility))

    case Storage.object_arriving(
           serving_key,
           arriving_opts(entry, socket, constraints, media_type)
         ) do
      {:ok, write_key} ->
        {:external, uploader, meta} =
          Storage.upload_target(write_key,
            content_type: media_type,
            content_length: entry.client_size
          )

        # Recorded here because every upload passes through this place, and a
        # form only accepts keys it issued.
        meta = Map.merge(meta, %{uploader: uploader, key: write_key, serving_key: serving_key})

        {:ok, meta,
         AttachmentKeys.mint_attachment_key(socket, serving_key, Map.get(entry, :upload_config))}

      # The host refused the object. Nothing is written yet, so the entry fails.
      {:error, reason} ->
        Logger.error(
          "upload of #{serving_key} refused by the object lifecycle: #{inspect(reason)}"
        )

        {:error, %{error: "upload_refused"}, socket}
    end
  end

  @doc """
  The text of an upload entry's error, to show where the file was picked.

  It handles every error `Phoenix.Component.upload_errors/2` can return. A
  picker that knows only the built-in atoms would crash the page the first
  time the presigner refuses an entry.
  """
  def upload_error_message(:too_large), do: gettext("Too large")
  def upload_error_message(:too_many_files), do: gettext("You have selected too many files")

  def upload_error_message(:not_accepted),
    do: gettext("You have selected an unacceptable file type")

  def upload_error_message(:external_client_failure), do: gettext("External Client Failure")

  # The presigner refused the entry, so nothing was uploaded.
  def upload_error_message({:external_metadata_failure, _meta}),
    do: gettext("This file was refused and has not been uploaded")

  # The store refused a socket upload.
  def upload_error_message(:not_stored),
    do: gettext("This file was refused and has not been uploaded")

  def upload_error_message(error) when is_atom(error), do: Utils.humanize(error)
  def upload_error_message(_error), do: gettext("This file could not be uploaded")

  @doc false
  def arriving_opts(entry, socket, constraints, media_type) do
    [
      source: :upload_form,
      accepts: Keyword.get(constraints, :accepts),
      max_bytes: attachment_max_bytes(constraints),
      content_type: media_type,
      byte_size: entry.client_size,
      filename: entry.client_name,
      resource: socket.assigns.resource,
      # A create form has no record yet, so the link is stamped at save.
      resource_id: socket.assigns |> Map.get(:record) |> record_id(),
      scope: Map.get(socket.assigns, :scope)
    ]
  end

  defp record_id(%{id: id}), do: id
  defp record_id(_record), do: nil

  @doc false
  def build_attachment_key(entry, socket, visibility) do
    directory = key_directory(socket.assigns.resource)
    "#{visibility}/#{directory}/#{entry.uuid}-#{safe_filename(entry.client_name)}"
  end

  # The directory in an upload's key: the resource's `plural_name`, or its short
  # name when it has none.
  defp key_directory(resource) do
    Ash.Resource.Info.plural_name(resource) || Ash.Resource.Info.short_name(resource)
  end

  @doc """
  Turns a file name sent by the browser into a segment that is safe in a
  storage key.

  The file name in a key is only there to be read by people. A UUID makes
  the key unique, and `original_filename` keeps the real name for display.
  This function keeps characters that are unsafe in a URL (spaces,
  parentheses, `#`, unicode and so on) out of the key, and so out of the
  URL. It cleans both the base name and the extension. The extension keeps
  only `[a-z0-9]`, so a name like `report.jp g` or `x.htm<b>l` cannot put
  spaces, control bytes or markup into the key.

  It also stops path traversal. `Path.basename/2` removes every directory
  part, and replacing `[^a-z0-9]+` removes `.` and `/`. So a `client_name`
  like `../../public/evil.html` can never leave its prefix. Every function
  that builds an upload key from a name the browser controls MUST pass the
  name through this function.

      iex> AshQuick.LiveView.AttachmentUpload.safe_filename("../My Doc (1).PDF")
      "my-doc-1.pdf"
  """
  def safe_filename(name) when is_binary(name) do
    ext = name |> Path.extname() |> slug_extension()

    base =
      name
      |> Path.basename(Path.extname(name))
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/u, "-")
      |> String.trim("-")

    case base do
      "" -> "file" <> ext
      base -> base <> ext
    end
  end

  def safe_filename(_), do: "file"

  # Reduces `.ext` to a dot plus `[a-z0-9]`. Drops it when nothing is left, so
  # `x/..` gives "file", not "file.".
  defp slug_extension("." <> rest) do
    case rest |> String.downcase() |> String.replace(~r/[^a-z0-9]+/u, "") do
      "" -> ""
      cleaned -> "." <> cleaned
    end
  end

  defp slug_extension(_), do: ""

  @doc false
  def infer_attachment_file_type(filename) when is_binary(filename) do
    ext = filename |> safe_filename() |> Path.extname()

    Enum.find_value(@attachment_media_types, fn {class, types} ->
      if List.keymember?(types, ext, 0), do: class
    end)
  end

  def infer_attachment_file_type(_), do: nil
end
