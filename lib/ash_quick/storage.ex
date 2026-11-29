defmodule AshQuick.Storage do
  @moduledoc """
  Stores uploaded files and exports, and builds the URLs that serve them.

  This module is also the behaviour a storage implements. Three ship with
  AshQuick:

    * `AshQuick.Storage.S3` — the default. An S3-compatible bucket the
      browser can reach, through ExAws.
    * `AshQuick.Storage.S3.Proxy` — a bucket only the application can reach.
      The application streams files to the browser through its own plug.
    * `AshQuick.Storage.Local` — the server's disk, served through its own
      plug. For an application on one node, or on a shared volume.

  Or point it at a module of your own:

      config :ash_quick, storage: MyApp.Uploads.ObjectStore

  ## The callbacks

    * `c:url/2` — a URL a page can show a file from
    * `c:download_url/2` — a URL that downloads a file under a file name
    * `c:put_file/3` — stores a file the server holds, such as an export
    * `c:upload_target/2` — optional. Where a browser sends a picked file.
    * `c:delete_expired/3` — optional. Deletes old exports.
    * `c:object_arriving/2`, `c:object_states/2` and `c:object_referenced/4`
      — optional. See "Object lifecycle" below.

  ## Public and private files

  The key's prefix decides who can read a file:

    * `public/...` — `url_for/2` asks the storage for a `:public` URL. With
      `AshQuick.Storage.S3` that is a plain HTTPS URL to the bucket, which
      anyone can read.
    * any other prefix — it asks for a `:private` URL, which is signed and
      stops working after a short time. With S3 that is a presigned `GET`.

  The upload code picks the prefix from the field's `:visibility`
  constraint.

  ## The bucket policy

  AshQuick expects one S3-compatible bucket. It sets no ACL on any object,
  so the bucket's policy must make these two things true:

    * A read under `public/*` works without authentication.
    * A read under any other prefix fails without authentication, and works
      with a signed URL.

  So create the bucket as private, add a policy that grants anonymous
  `GetObject` on `public/*` and nothing else, and make sure "Block Public
  Access" (or its equivalent) does not block that policy. The policy syntax
  depends on the provider.

  ## Who gets a signed URL

  A signed URL is made when a page shows the record. So the Ash policies
  that let a user read the record also decide who gets the URL.

  Anyone who holds a signed URL can fetch the file until the URL expires,
  even a user who has since lost access. The short lifetime limits this.
  Pass `:expires_in` to make it shorter.

  ## Browser uploads

  A picked file is uploaded in one of two ways:

    * **External** — when the storage implements `c:upload_target/2`. The
      browser writes the file straight to the store. The callback returns
      the name of a LiveView client uploader and the metadata it needs.
      AshQuick ships one uploader, `S3`, as colocated JS. `withAshQuick`
      adds it to your LiveSocket options:

          new LiveSocket("/live", Socket, withAshQuick({...}))

    * **Socket** — when it does not. The file travels over the LiveView
      socket to the server, and AshQuick passes it to `c:put_file/3` when
      the upload completes. Nothing needs to be registered in the browser.
      If the store refuses the file, it is left off the form and a flash
      says it was not uploaded.

  `c:put_file/3` runs in the LiveView process, so the page waits while a
  socket upload is written. Use socket uploads for a store that is fast to
  write to, such as `AshQuick.Storage.Local`, or one the browser cannot
  reach, such as `AshQuick.Storage.S3.Proxy`. A remote store the browser can
  reach should implement `c:upload_target/2`.

  ## Object lifecycle

  Three optional callbacks let your storage do something with an uploaded
  file before it is served, such as a virus scan:

    * `c:object_arriving/2` — a file is about to be written. It returns the
      key to write the bytes to.
    * `c:object_states/2` — which files can be served yet
    * `c:object_referenced/4` — a saved record now points at these files

  A storage without them writes each file straight to its key and serves
  every file. `AshQuick.Storage.S3` implements none of them.

  ### Holding a file somewhere else first

  `c:object_arriving/2` gets the **serving key**: where the file must end up
  for `url_for/2` to find it. It returns the key the bytes are written to.
  A storage that holds files somewhere else first, such as a quarantine
  prefix, returns that key. AshQuick writes the bytes there, and the saved
  record still points at the serving key.

  Your storage must then move the file to the serving key. Until it does,
  `c:object_states/2` reports the file as `:processing`.

  ### Files that cannot be served yet

  `url_for/2` returns `{:ok, url}`, `:processing` or `:rejected`, so a page
  can show a placeholder instead of a broken image. This is for display
  only. The protection is the key itself: a held file is not at the key the
  URL points to.

  Reading the state costs one lookup. A page that shows several attachments
  calls `states_for/2` once and passes the result as `:states`.

  ### The scope

  Each lifecycle callback gets the request's `:scope` in its opts, so your
  storage can act as the person behind the request. It is `nil` outside a
  request, such as in a seed or a job.

  A storage that exports only the older `object_states/1` or
  `object_referenced/3`, which take no opts, is still called.
  """

  alias AshQuick.AshTypes.Attachment.Value

  @default_ttl_seconds 3600

  @typedoc "The key of a stored file."
  @type key :: String.t()

  @typedoc """
  Whether a file can be served.

    * `:ready` — it can be served.
    * `:processing` — not yet. The file is not at its serving key.
    * `:rejected` — the storage refused it. It will never be served.
  """
  @type state :: :ready | :processing | :rejected

  @typedoc """
  A URL, or the reason there is none. See `t:state/0`.
  """
  @type resolution :: {:ok, String.t()} | :processing | :rejected

  @typedoc """
  Where a browser sends a picked file: the name of a LiveView client uploader
  registered on your `LiveSocket`, and the metadata that uploader reads
  (`entry.meta` in the browser). AshQuick adds `:key` and `:serving_key` to
  the metadata.
  """
  @type upload_target :: {:external, uploader :: String.t(), meta :: map()}

  @doc """
  A URL a page can show `key` from.

  Options:

    * `:visibility` — `:public` for a `public/*` key, `:private` for any
      other. A `:public` URL may be permanent and need no authentication. A
      `:private` URL must stop working after `:expires_in`.
    * `:expires_in` — how long a `:private` URL works, in seconds. Defaults
      to `#{@default_ttl_seconds}` (1 hour).
  """
  @callback url(key(), opts :: keyword()) :: String.t()

  @doc """
  A URL that downloads `key` as a file named `:filename`, instead of showing
  it in the browser. Exports use it.

  Options:

    * `:filename` — the name the browser saves the file under. Required.
    * `:expires_in` — how long the URL works, in seconds. Defaults to
      `#{@default_ttl_seconds}`.
  """
  @callback download_url(key(), opts :: keyword()) :: String.t()

  @doc """
  Stores the local file at `path` under `key`. It is used for a file the
  server holds: an export, or a browser upload that came over the socket
  (see "Browser uploads" above).

  Options:

    * `:content_type` — the file's media type, when known.
  """
  @callback put_file(key(), path :: Path.t(), opts :: keyword()) :: :ok | {:error, term()}

  @doc """
  Where the browser writes a picked file for `key`. See "Browser uploads"
  above.

  It is called once for each picked file, after `c:object_arriving/2`, with
  the key that callback returned. The target must hold the browser to these
  options, so that it cannot store something else under the key:

    * `:content_type` — the type the file's extension stands for, which is
      one the field accepts. It is never the type the browser declared. The
      store must refuse a body sent as any other type.
    * `:content_length` — the size the browser declared, in bytes. The store
      must refuse a body of any other length. This is the size limit the
      server enforces: `max_file_size` on `allow_upload/3` limits only what
      the browser offers.
    * `:expires_in` — how long the target can be used, in seconds.

  `AshQuick.Storage.S3` signs the type and the length as headers, so a `PUT`
  with another type or size fails signature validation.

  Optional. Without it, uploads come over the LiveView socket and are stored
  with `c:put_file/3`.
  """
  @callback upload_target(key(), opts :: keyword()) :: upload_target()

  @doc """
  A file is about to be written for `serving_key`. Returns the key to write
  the bytes to.

  It is called once for each file, before the bytes are written: when the
  file is picked for an external upload, and just before `c:put_file/3` for
  a socket upload. Use it to record the file and to choose where the bytes
  go. A picked file is not yet a saved one. To wait until a record points at
  the file, use `c:object_referenced/4`.

  `opts` holds what is known about the file. Every key is optional:

    * `:accepts` — the kinds of file the field allows
      (`[:image, :video, :document]`)
    * `:max_bytes` — the field's size limit, in bytes
    * `:content_type` — the type the file's extension stands for, which is
      one the field accepts (not the type the client declared)
    * `:byte_size` — the size the client declared
    * `:filename` — the original file name
    * `:source` — where the upload comes from, such as `:upload_form`
    * `:resource` — the resource the field belongs to
    * `:resource_id` — the record's id, when the record already exists
    * `:scope` — the request's scope

  Optional. Without it, the bytes go to `serving_key`.
  """
  @callback object_arriving(serving_key :: key(), opts :: keyword()) ::
              {:ok, key()} | {:error, term()}

  @doc """
  The states of `keys`, in one read.

  The result needs only the keys that are not `:ready`. A key that is not in
  the result counts as `:ready`.

  It is called when a page is drawn, once for each attachment field. `opts`:

    * `:scope` — the request's scope, or `nil` outside a request

  Optional. Without it, every file is `:ready`. A module that exports only
  the older `object_states/1` is called with `keys` alone.
  """
  @callback object_states(keys :: [key()], opts :: keyword()) :: %{optional(key()) => state()}

  @doc "The older form, without `opts`. Prefer `c:object_states/2`."
  @callback object_states(keys :: [key()]) :: %{optional(key()) => state()}

  @doc """
  A saved record now points at `keys`.

  It is called after a record with attachments is created or updated. A file
  is stored as soon as it is picked, so this call is how a storage tells a
  file that was saved with a record from one whose form was abandoned.

  It runs inside the save. `opts`:

    * `:scope` — the scope the form was submitted with

  Optional. A module that exports only the older `object_referenced/3` is
  called without `opts`.
  """
  @callback object_referenced(
              keys :: [key()],
              resource :: module(),
              resource_id :: term(),
              opts :: keyword()
            ) :: :ok | {:error, term()}

  @doc "The older form, without `opts`. Prefer `c:object_referenced/4`."
  @callback object_referenced(keys :: [key()], resource :: module(), resource_id :: term()) ::
              :ok | {:error, term()}

  @doc """
  Deletes every file under `prefix` that was last written more than
  `max_age` seconds ago. Returns how many it deleted.

  Optional. `AshQuick.Storage.Sweeper` calls it with `"exports"` to delete
  exports older than `AshQuick.Config.export_retention/0`. A storage without
  it keeps its exports until you remove them. For a bucket, add a lifecycle
  rule on the `exports/` prefix.
  """
  @callback delete_expired(prefix :: key(), max_age :: pos_integer(), opts :: keyword()) ::
              {:ok, non_neg_integer()} | {:error, term()}

  @optional_callbacks delete_expired: 3,
                      upload_target: 2,
                      object_arriving: 2,
                      object_states: 2,
                      object_states: 1,
                      object_referenced: 4,
                      object_referenced: 3

  @doc """
  Returns `{:ok, url}` for an attachment value, or `:processing` or
  `:rejected` when the file cannot be served.

  Options:

    * `:states` — a `%{key => state}` map from `states_for/2`. A key that is
      not in it is `:ready`. Pass it when you show more than one attachment.
      Without it, each call makes its own lookup.
    * `:scope` — the request's scope, used for the lookup when `:states` is
      not given. See `c:object_states/2`.
    * `:variant` — which version of the file to serve. Only `:original`, the
      default, exists. Anything else raises.
    * `:expires_in` — how long a private URL works, in seconds. Defaults to
      `#{@default_ttl_seconds}` (1 hour). See `c:url/2`.
  """
  @spec url_for(Value.t(), keyword()) :: resolution()
  def url_for(value, opts \\ [])

  def url_for(%Value{key: key} = value, opts) when is_binary(key) do
    validate_variant!(Keyword.get(opts, :variant, :original))

    case state(key, opts) do
      :ready -> {:ok, serving_url(value, opts)}
      withheld -> withheld
    end
  end

  @doc """
  The states of several attachment values, or plain keys, in one read.

  A key that is not in the result is `:ready`, which is how `url_for/2`
  reads it. Pass the page's scope as `scope:`. See `c:object_states/2`.

      iex> AshQuick.Storage.states_for([])
      %{}
  """
  @spec states_for([Value.t() | String.t()], keyword()) :: %{optional(key()) => state()}
  def states_for(values, opts \\ []) do
    values
    |> Enum.flat_map(fn
      %Value{key: key} when is_binary(key) -> [key]
      key when is_binary(key) -> [key]
      _other -> []
    end)
    |> Enum.uniq()
    |> object_states(Keyword.take(opts, [:scope]))
  end

  @doc """
  Every attachment key `record` holds, including the ones inside embedded
  resources.

  Only attributes are read, so nothing is loaded. Anything that is not a
  record of an Ash resource gives `[]`.

      iex> AshQuick.Storage.attachment_keys(nil)
      []
  """
  @spec attachment_keys(struct() | nil) :: [String.t()]
  def attachment_keys(%resource{} = record) do
    if Ash.Resource.Info.resource?(resource) do
      resource
      |> Ash.Resource.Info.attributes()
      |> Enum.flat_map(&keys_in(Map.get(record, &1.name)))
      |> Enum.uniq()
    else
      []
    end
  end

  def attachment_keys(_record), do: []

  @doc false
  # Every attachment key inside one attribute's value: an attachment, a list of
  # them, or a union, a typed map or an embed holding any of those.
  def keys_in(%Value{key: key}) when is_binary(key), do: [key]
  def keys_in(values) when is_list(values), do: Enum.flat_map(values, &keys_in/1)
  def keys_in(%Ash.Union{value: value}), do: keys_in(value)

  def keys_in(values) when is_map(values) and not is_struct(values),
    do: values |> Map.values() |> keys_in()

  # Everything else a struct-valued attribute can hold — a `DateTime`, an
  # `Ash.NotLoaded`, a `Money` — is not an Ash resource and stops the walk here.
  def keys_in(%resource{} = embedded) do
    if Ash.Resource.Info.resource?(resource) and Ash.Resource.Info.embedded?(resource),
      do: attachment_keys(embedded),
      else: []
  end

  def keys_in(_value), do: []

  # A prefetched map is the whole batch, so a missing key means "no state
  # held" rather than "not fetched yet".
  defp state(key, opts) do
    case Keyword.fetch(opts, :states) do
      {:ok, states} -> Map.get(states, key, :ready)
      :error -> Map.get(object_states([key], Keyword.take(opts, [:scope])), key, :ready)
    end
  end

  defp validate_variant!(:original), do: :ok

  defp validate_variant!(variant) do
    raise ArgumentError,
          "unknown attachment variant #{inspect(variant)}; only :original is served today"
  end

  defp serving_url(%Value{key: key}, opts) do
    impl().url(key, [visibility: visibility(key)] ++ Keyword.take(opts, [:expires_in]))
  end

  # Anchored, so a `public/` nested under another prefix (a quarantine, say)
  # is private.
  defp visibility("public/" <> _rest), do: :public
  defp visibility(_key), do: :private

  @doc """
  How the configured storage takes browser uploads: `:external` when it
  implements `c:upload_target/2`, and `:socket` when it does not.
  """
  @spec upload_mode() :: :external | :socket
  def upload_mode do
    impl = impl()

    if Code.ensure_loaded?(impl) and function_exported?(impl, :upload_target, 2),
      do: :external,
      else: :socket
  end

  @doc "See `c:upload_target/2`."
  @spec upload_target(key(), keyword()) :: upload_target()
  def upload_target(key, opts \\ []) when is_binary(key), do: impl().upload_target(key, opts)

  @doc """
  A download URL for any key. Use it for a file the server made, such as an
  export, which has no attachment value to give to `url_for/2`.

  Raises without a `:filename`. See `c:download_url/2`.
  """
  @spec download_url(key(), keyword()) :: String.t()
  def download_url(key, opts) when is_binary(key) do
    case Keyword.get(opts, :filename) do
      filename when is_binary(filename) and filename != "" -> impl().download_url(key, opts)
      _missing -> raise ArgumentError, "download_url/2 needs a :filename to download as"
    end
  end

  @doc "See `c:put_file/3`."
  @spec put_file(key(), Path.t(), keyword()) :: :ok | {:error, term()}
  def put_file(key, path, opts \\ []) when is_binary(key) and is_binary(path) do
    impl = impl()
    call(impl, :put_file, fn -> impl.put_file(key, path, opts) end)
  end

  @exports_prefix "exports"

  @doc """
  Deletes the exports older than `AshQuick.Config.export_retention/0`.
  Returns how many it deleted.

  Returns `{:ok, 0}` and deletes nothing when the retention is `nil`, or
  when the configured storage does not implement `c:delete_expired/3`.
  """
  @spec sweep_exports(keyword()) :: {:ok, non_neg_integer()} | {:error, term()}
  def sweep_exports(opts \\ []) do
    impl = impl()

    with retention when is_integer(retention) <- AshQuick.Config.export_retention(),
         true <- Code.ensure_loaded?(impl) and function_exported?(impl, :delete_expired, 3) do
      call(impl, :delete_expired, fn -> impl.delete_expired(@exports_prefix, retention, opts) end)
    else
      _nothing_to_sweep -> {:ok, 0}
    end
  end

  @doc """
  See `c:object_arriving/2`. Returns `{:ok, serving_key}` when the storage
  does not implement it.
  """
  def object_arriving(serving_key, opts \\ []),
    do: lifecycle(:object_arriving, [serving_key, opts], {:ok, serving_key})

  @doc """
  See `c:object_states/2`. Returns `%{}` when the storage does not implement
  it.
  """
  def object_states(keys, opts \\ [])
  def object_states([], _opts), do: %{}
  def object_states(keys, opts), do: lifecycle(:object_states, [keys], opts, %{})

  @doc """
  See `c:object_referenced/4`. Returns `:ok` when the storage does not
  implement it.
  """
  def object_referenced(keys, resource, resource_id, opts \\ [])
  def object_referenced([], _resource, _resource_id, _opts), do: :ok

  def object_referenced(keys, resource, resource_id, opts),
    do: lifecycle(:object_referenced, [keys, resource, resource_id], opts, :ok)

  @doc false
  # RFC 6266: a plain-ASCII `filename` for old clients, with quotes and
  # backslashes dropped so it cannot end the quoted string early, and the
  # exact name in `filename*` for every client that reads it.
  def attachment_disposition(filename) do
    fallback = String.replace(filename, ~r/[^\x20-\x7E]|["\\]/u, "_")
    encoded = URI.encode(filename, &URI.char_unreserved?/1)
    ~s(attachment; filename="#{fallback}"; filename*=UTF-8''#{encoded})
  end

  defp impl, do: AshQuick.Config.storage()

  # The lifecycle callbacks are optional, so a storage module that leaves one
  # out is answered for it here rather than made to say "nothing" three times.
  defp lifecycle(callback, args, passthrough) do
    impl = impl()

    if Code.ensure_loaded?(impl) and function_exported?(impl, callback, length(args)),
      do: call(impl, callback, fn -> apply(impl, callback, args) end),
      else: passthrough
  end

  # `object_states` and `object_referenced` took no opts before the scope was
  # passed. A module written against that arity is still called with it, so
  # adding `opts` is not a change every host has to make on the same day.
  defp lifecycle(callback, args, opts, passthrough) do
    impl = impl()
    Code.ensure_loaded?(impl)

    cond do
      function_exported?(impl, callback, length(args) + 1) ->
        call(impl, callback, fn -> apply(impl, callback, args ++ [opts]) end)

      function_exported?(impl, callback, length(args)) ->
        call(impl, callback, fn -> apply(impl, callback, args) end)

      true ->
        passthrough
    end
  end

  # A call that may reach the storage itself, timed as
  # `[:ash_quick, :storage, :call]` (see `AshQuick.Telemetry`).
  defp call(impl, operation, fun) do
    AshQuick.Telemetry.span([:storage, :call], %{operation: operation, storage: impl}, fn ->
      answer = fun.()
      {answer, %{result: if(match?({:error, _}, answer), do: :error, else: :ok)}}
    end)
  end

  defmodule S3 do
    @moduledoc """
    The default `AshQuick.Storage`: ExAws with the bucket from
    `AshQuick.Config.s3_bucket/0` and the host from
    `AshQuick.Config.s3_host/0`.

    The browser uploads straight to the bucket. `upload_target/2` gives it a
    presigned `PUT` for the `S3` client uploader that AshQuick ships (see
    "Browser uploads" in `AshQuick.Storage`).

    ## CORS

    That `PUT` goes to another origin, so the bucket's CORS rules must allow
    `PUT` from your application's origin, with the `Content-Type` header.
    Without them, uploads fail before any byte is sent. On S3:

        [
          {
            "AllowedOrigins": ["https://app.example.com"],
            "AllowedMethods": ["PUT"],
            "AllowedHeaders": ["content-type"]
          }
        ]

    An S3-compatible store has the same setting under its own name.

    The browser must be able to reach the bucket. For a bucket only the
    application can reach, use `AshQuick.Storage.S3.Proxy`.

    ## Options on every callback

      * `:bucket` and `:host` — used in place of the configured ones. A
        storage module of your own can set `:storage` to itself and call
        this module with its own bucket:

            def url(key, opts) do
              AshQuick.Storage.S3.url(key, [bucket: "mine"] ++ opts)
            end

      * `:ex_aws` — overrides for the ExAws `:s3` configuration, as
        `ExAws.request/2` takes them. They apply to the request
        `put_file/3` makes, and to the endpoint and credentials the other
        callbacks sign for.

    ## S3-compatible stores

    URLs put the bucket in the host name (`https://bucket.host/key`), as
    AWS prefers. For a store that only answers path-style URLs
    (`https://host/bucket/key`), such as MinIO without `MINIO_DOMAIN`, set
    `virtual_host: false`.

    ExAws's own requests (`put_file/3`, and the reads of
    `AshQuick.Storage.S3.Proxy`) are path-style unless `virtual_host` is
    `true`. So when it is not set, they and the URLs use different styles.
    AWS accepts both.

        config :ex_aws, :s3,
          scheme: "https://",
          host: "minio.internal",
          port: 9000,
          virtual_host: false

    Public URLs use the same endpoint, unless `:s3_host` (or a `:host` opt)
    names another host, which is then used over `https`.
    """
    @behaviour AshQuick.Storage

    @default_ttl_seconds 3600

    @impl true
    def url(key, opts) do
      case Keyword.get(opts, :visibility, :private) do
        :public -> public_url(key, opts)
        :private -> presigned_get_url(key, opts)
      end
    end

    @impl true
    def download_url(key, opts) do
      filename = Keyword.fetch!(opts, :filename)

      presigned_get_url(
        key,
        Keyword.put(opts, :query_params, [
          {"response-content-disposition", AshQuick.Storage.attachment_disposition(filename)}
        ])
      )
    end

    @impl true
    def put_file(key, path, opts) do
      s3_opts =
        case Keyword.get(opts, :content_type) do
          nil -> []
          content_type -> [content_type: content_type]
        end

      path
      |> ExAws.S3.Upload.stream_file()
      |> ExAws.S3.upload(bucket(opts), key, s3_opts)
      |> ExAws.request(Keyword.get(opts, :ex_aws, []))
      |> case do
        {:ok, _} -> :ok
        {:error, term} -> {:error, term}
      end
    end

    @doc """
    A presigned `PUT` for the `S3` client uploader.

    `:content_type` and `:content_length` are signed as headers. A `PUT`
    that sends another `Content-Type`, or a body of another length, fails
    signature validation. That is how the server enforces the stored type
    and the size limit.

    The metadata includes the `:content_type`, so the uploader sends the
    header the URL was signed for.
    """
    @impl true
    def upload_target(key, opts) do
      content_type = Keyword.get(opts, :content_type)

      headers =
        []
        |> maybe_param("content-length", Keyword.get(opts, :content_length))
        |> maybe_param("content-type", content_type)

      url =
        presigned_url(bucket(opts), :put, key, [expires_in: ttl(opts), headers: headers], opts)

      meta = if content_type, do: %{url: url, content_type: content_type}, else: %{url: url}
      {:external, "S3", meta}
    end

    @doc """
    The public URL of `key`. It is not signed. The bucket policy is what
    allows the read. Opts: `:bucket`, `:host`, `:ex_aws`.
    """
    def public_url(key, opts \\ []) do
      config = ex_aws_config(opts)

      base =
        case Keyword.get_lazy(opts, :host, &AshQuick.Config.s3_host/0) do
          nil -> "#{config.scheme}#{config.host}#{port(config)}"
          host -> "https://#{host}"
        end

      %URI{scheme: scheme, authority: authority} = URI.parse(base)
      bucket = bucket(opts)

      if virtual_host?(config),
        do: "#{scheme}://#{bucket}.#{authority}/#{encode_key(key)}",
        else: "#{scheme}://#{authority}/#{bucket}/#{encode_key(key)}"
    end

    @doc """
    A presigned `GET` for `key`. Opts: `:bucket`, `:expires_in`, `:ex_aws`
    and `:query_params`, which are extra signed query params such as
    `response-content-disposition`.
    """
    def presigned_get_url(key, opts \\ []) do
      presigned_url(
        bucket(opts),
        :get,
        key,
        [expires_in: ttl(opts), query_params: Keyword.get(opts, :query_params, [])],
        opts
      )
    end

    defp bucket(opts), do: Keyword.get_lazy(opts, :bucket, &AshQuick.Config.s3_bucket/0)

    defp ttl(opts), do: Keyword.get(opts, :expires_in, @default_ttl_seconds)

    defp maybe_param(params, _name, nil), do: params
    defp maybe_param(params, name, value), do: [{name, to_string(value)} | params]

    defp encode_key(key) do
      key
      |> String.split("/")
      |> Enum.map_join("/", &URI.encode(&1, fn c -> URI.char_unreserved?(c) end))
    end

    defp presigned_url(bucket, method, key, opts, store_opts) do
      config = ex_aws_config(store_opts)

      {:ok, url} =
        ExAws.S3.presigned_url(
          config,
          method,
          bucket,
          key,
          [virtual_host: virtual_host?(config)] ++ opts
        )

      url
    end

    defp ex_aws_config(opts), do: ExAws.Config.new(:s3, Keyword.get(opts, :ex_aws, []))

    # Virtual-hosted URLs (`bucket.host/key`) unless the ExAws configuration
    # says `virtual_host: false`, for a store that only answers path-style
    # ones (`host/bucket/key`).
    defp virtual_host?(config), do: Map.get(config, :virtual_host, true) != false

    # As ExAws builds the URLs it signs: no port when it is a default one.
    defp port(%{port: port}) when port in [nil, "", 80, "80", 443, "443"], do: ""
    defp port(%{port: port}), do: ":#{port}"
    defp port(_config), do: ""
  end
end
