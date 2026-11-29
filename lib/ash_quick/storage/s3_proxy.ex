defmodule AshQuick.Storage.S3.Proxy do
  @moduledoc """
  An `AshQuick.Storage` over an S3-compatible bucket that only the application
  can reach.

  `AshQuick.Storage.S3` sends the browser to the bucket: a presigned or
  public bucket URL to read an object, and a presigned `PUT` to upload one.
  That needs a bucket the reader's browser can reach. This module keeps the
  browser on the app's origin:

    * Every URL it gives points at `AshQuick.Storage.S3.Proxy.Plug`, which
      reads the object from the bucket and streams it to the browser.
    * Browser uploads come over the LiveView socket, and the server writes
      them to the bucket with `AshQuick.Storage.S3.put_file/3`.

  So the bucket can be on a private network, or can deny every request
  that is not signed with the app's credentials. It needs no bucket policy
  for `public/*`, no CORS rules, and nothing in a Content Security Policy.

  The cost: every byte passes through the app twice, once in and once out.
  And the page waits while an upload is written to the bucket (see "Browser
  uploads" in `AshQuick.Storage`). Use `AshQuick.Storage.S3` for a bucket
  the browser can reach.

  ## Setting it up

      config :ash_quick, storage: AshQuick.Storage.S3.Proxy

      config :ash_quick, AshQuick.Storage.S3.Proxy,
        bucket: "my-app-uploads",
        endpoint: MyAppWeb.Endpoint

  In the router, outside any pipeline:

      forward "/ash_quick/files", AshQuick.Storage.S3.Proxy.Plug

  Configure ExAws as for `AshQuick.Storage.S3`: credentials, region and,
  for a store other than AWS, the `:s3` host under `config :ex_aws`. If
  this bucket uses another host or other credentials than the rest of the
  app's S3 traffic, give them in `:ex_aws`.

  The options are read when they are used, so `config/runtime.exs` can set
  them:

    * `:bucket` — the bucket that holds the objects. Defaults to
      `AshQuick.Config.s3_bucket/0`.
    * `:endpoint` — the Phoenix endpoint whose `secret_key_base` signs the
      links to private objects. Required unless `:secret_key_base` is
      given.
    * `:secret_key_base` — the key to sign with, in place of an endpoint's.
    * `:at` — the path the plug is forwarded at. Every URL is built from
      it. Defaults to `"/ash_quick/files"`. Inside a router `scope`, give
      the full path, with the scope's prefix. `mix ash_quick.check` reports
      a router that does not forward it.
    * `:ex_aws` — overrides for every `ExAws` request this store makes, as
      `ExAws.request/2` takes them: `host:`, `scheme:`, `port:`,
      `access_key_id:` and the rest of the `:s3` service's configuration.
      Defaults to none, so `config :ex_aws` is used as it is.
    * `:chunk_size` — how many bytes the plug reads from the bucket in one
      request while it streams an object. Defaults to 5 MiB, so a response
      holds at most that much of an object in memory at one time.

  Set them in configuration. Links are built from the configuration, and
  the plug and `mix ash_quick.check` read it too. A bucket or a secret
  given only on the router's forward would give links to an object the
  plug looks for in another bucket, or with a token it cannot verify. Each
  callback and the plug also take the options in their opts, and those win
  over the configured ones.

  ## Adding to it

  A host that wants the lifecycle callbacks
  (`c:AshQuick.Storage.object_arriving/2` and the rest) writes its own
  module, and sets `:storage` to it:

      defmodule MyApp.Uploads.Store do
        use AshQuick.Storage.S3.Proxy

        @impl true
        def object_arriving(serving_key, opts), do: ...
      end

  `use` delegates `url/2`, `download_url/2` and `put_file/3` to this
  module. Each can be overridden. It also marks the module as built on this
  one, so `mix ash_quick.check` still checks the router's forward.

  ## What a URL grants

  A `public/*` object is served to anyone who asks for its path. Every
  other object needs the token on its link. The token is a `Phoenix.Token`
  that names the key. It is signed with the endpoint's secret and valid for
  `:expires_in` seconds.

  Like a presigned URL, the link works for anyone who has it, until it
  expires. It is given only to a page that was allowed to render the
  object. A link with no token, with a changed or expired token, or with a
  token made for another key gets a `404`. So does a key the bucket does
  not hold.

  The token of a download link also holds the filename, so the browser
  saves the object under that name and does not show it.

  ## Keys

  A requested key is refused, before its link is checked, when it has an
  empty segment, `.` or `..`, a backslash or a NUL byte, encoded or not.
  ExAws puts dot segments into the bucket's URL as they are, and anything
  between the app and the bucket may resolve them. Without this check,
  `public/../private/x` could be allowed as a public key and read as a
  private one.

  A key with a `?` or a `#` is refused too. The keys AshQuick writes never
  have one, so such a request names nothing AshQuick stored, and it is not
  passed on to the bucket.

  `put_file/3` refuses the same keys, so nothing is stored that could not
  be served.

  ## Serving uploads from the application's origin

  An uploaded file is served from the same origin as the pages. So a file
  that a browser would run (HTML, SVG, XML) must not be shown as a page.
  Every response has `x-content-type-options: nosniff` and a
  `content-security-policy` that sandboxes it. Only images (not SVG),
  audio, video, PDFs and plain text are shown inline. Everything else is
  sent as an attachment. The media type comes from the key's extension. It
  does not come from the type the object was stored with, because the
  uploading browser declared that one.
  """
  @behaviour AshQuick.Storage

  alias AshQuick.Storage.Served

  @doc false
  defmacro __using__(_opts) do
    quote do
      @behaviour AshQuick.Storage

      @doc false
      def __ash_quick_s3_proxy__, do: true

      @impl AshQuick.Storage
      def url(key, opts), do: AshQuick.Storage.S3.Proxy.url(key, opts)

      @impl AshQuick.Storage
      def download_url(key, opts), do: AshQuick.Storage.S3.Proxy.download_url(key, opts)

      @impl AshQuick.Storage
      def put_file(key, path, opts), do: AshQuick.Storage.S3.Proxy.put_file(key, path, opts)

      defoverridable url: 2, download_url: 2, put_file: 3
    end
  end

  @doc """
  Whether `storage` stores its objects through this module: it is this
  module, or it was written with `use AshQuick.Storage.S3.Proxy`.
  """
  @spec backs?(module()) :: boolean()
  def backs?(__MODULE__), do: true

  def backs?(storage) when is_atom(storage),
    do: Code.ensure_loaded?(storage) and function_exported?(storage, :__ash_quick_s3_proxy__, 0)

  def backs?(_storage), do: false

  @impl true
  def url(key, opts), do: Served.url(__MODULE__, key, opts)

  @impl true
  def download_url(key, opts), do: Served.download_url(__MODULE__, key, opts)

  @doc """
  Writes the file at `path` to `key` in the bucket, through
  `AshQuick.Storage.S3.put_file/3`. A key the plug would refuse to serve (see
  "Keys" above) is refused here too, with `{:error, :invalid_key}`.
  """
  @impl true
  def put_file(key, path, opts) do
    if safe_key?(key) do
      s3_opts = opts |> Keyword.put(:bucket, bucket(opts)) |> Keyword.put(:ex_aws, ex_aws(opts))
      AshQuick.Storage.S3.put_file(key, path, s3_opts)
    else
      {:error, :invalid_key}
    end
  end

  @doc false
  # As `AshQuick.Storage.Served.safe_key?/1`, and no `?` or `#`. AshQuick never
  # writes such keys, so they are refused before anything is signed.
  def safe_key?(key), do: Served.safe_key?(key) and not String.contains?(key, ["?", "#"])

  @doc false
  def at(opts), do: Served.at(__MODULE__, opts)

  @doc false
  def bucket(opts) do
    case Served.option(__MODULE__, opts, :bucket) do
      bucket when is_binary(bucket) and bucket != "" -> bucket
      _unset -> AshQuick.Config.s3_bucket()
    end
  end

  @doc false
  def ex_aws(opts), do: Served.option(__MODULE__, opts, :ex_aws, [])

  defmodule Plug do
    @moduledoc """
    Serves the objects `AshQuick.Storage.S3.Proxy` stores. It reads each
    object from the bucket while it sends it.

    Forward to it at the storage's `:at` path, outside any pipeline. The
    link's token opens an object, not the session. A pipeline that checks
    the `accept` header or a CSRF token would block an image.

        forward "/ash_quick/files", AshQuick.Storage.S3.Proxy.Plug

    It answers `GET` and `HEAD`.

      * The object is read with one `HEAD`, and then with ranged `GET`s of
        `:chunk_size` bytes. Each chunk is sent before the next is read.
      * A request for one byte range (a video that seeks, a download that
        resumes) gets a `206` with that range. A request for several
        ranges gets the whole object.
      * The bucket's `ETag` and `Last-Modified` are passed on. An
        `if-none-match` that names the `ETag` gets a `304`. A range sent
        with an `if-range` that is not the object's `ETag` gets the whole
        object.
      * Each ranged `GET` is tied to the `ETag` from the `HEAD`. So when an
        object is replaced during a response, the response ends early and
        never mixes two versions.
      * A `HEAD` that `Plug.Head` turned into a `GET` is still answered
        without reading the object.

    When the bucket cannot be read, the answer is a `502`, and the reason
    is logged. A `403` from the bucket gets a `404`, because S3 answers
    `403` for a missing key that the credentials may not list. It is logged
    at debug level, because wrong credentials give a `403` too.

    Reads retry once, not ten times as ExAws does by default, so a reader
    does not wait long on a bucket that is down. Set
    `ex_aws: [retries: ...]` on the store to change it.

    Options given to the forward win over the configured ones. But links
    are built from the configuration only, so set `:bucket` and the signing
    secret there (see "Setting it up" in `AshQuick.Storage.S3.Proxy`).
    """
    @behaviour Elixir.Plug

    import Elixir.Plug.Conn

    require Logger

    alias AshQuick.Storage.S3.Proxy
    alias AshQuick.Storage.Served

    @default_chunk_size 5 * 1024 * 1024

    # A reader is waiting, so a failing bucket gets one retry instead of ExAws's
    # default ten. `:ex_aws` given to the store wins.
    @read_ex_aws [retries: [max_attempts: 2, base_backoff_in_ms: 100, max_backoff_in_ms: 1_000]]

    @impl true
    def init(opts), do: opts

    @impl true
    def call(%Elixir.Plug.Conn{method: method} = conn, opts) when method in ["GET", "HEAD"] do
      with {:ok, key} <- Served.request_key(conn),
           true <- Proxy.safe_key?(key),
           {:ok, filename} <- Served.grant(Proxy, conn, key, opts) do
        serve(conn, key, filename, opts)
      else
        _refused -> Served.not_found(conn)
      end
    end

    def call(conn, _opts), do: Served.not_found(conn)

    defp serve(conn, key, filename, opts) do
      bucket = Proxy.bucket(opts)
      ex_aws = Keyword.merge(@read_ex_aws, Proxy.ex_aws(opts))

      case head(bucket, ex_aws, key) do
        {:ok, object} ->
          source = {bucket, ex_aws, object.etag}

          conn
          |> Served.put_object_headers(key, filename)
          |> put_resp_header("content-type", MIME.from_path(key))
          |> put_resp_header("cache-control", Served.cache_control(key))
          |> put_resp_header("accept-ranges", "bytes")
          |> put_validators(object)
          |> respond(source, key, object, opts)

        :not_found ->
          Served.not_found(conn)

        {:error, reason} ->
          Logger.warning(
            "AshQuick.Storage.S3.Proxy could not read #{inspect(key)} from " <>
              "#{inspect(bucket)}: #{inspect(reason)}"
          )

          conn
          |> put_resp_content_type("text/plain")
          |> send_resp(502, "Bad Gateway")
          |> halt()
      end
    end

    defp respond(conn, source, key, object, opts) do
      if fresh?(conn, object),
        do: conn |> send_resp(304, "") |> halt(),
        else: send_object(conn, source, key, object, opts)
    end

    defp send_object(conn, source, key, %{size: size} = object, opts) do
      case range(conn, object) do
        :unsatisfiable ->
          conn
          |> put_resp_header("content-range", "bytes */#{size}")
          |> send_resp(416, "")
          |> halt()

        {first, last} when first > 0 or last < size - 1 ->
          conn
          |> put_resp_header("content-range", "bytes #{first}-#{last}/#{size}")
          |> send_range(206, source, key, {first, last}, opts)

        _whole ->
          send_range(conn, 200, source, key, {0, size - 1}, opts)
      end
    end

    # An empty object has no bytes to send.
    defp send_range(conn, status, _source, _key, {0, -1}, _opts),
      do: conn |> put_resp_header("content-length", "0") |> send_resp(status, "") |> halt()

    defp send_range(conn, status, source, key, {first, last}, opts) do
      conn = put_resp_header(conn, "content-length", Integer.to_string(last - first + 1))

      if head_request?(conn) do
        conn |> send_resp(status, "") |> halt()
      else
        conn
        |> send_chunked(status)
        |> stream(source, key, first, last, chunk_size(opts))
        |> halt()
      end
    end

    # One ranged `GET` per chunk. The status is already sent, so a failure
    # partway can only cut the response short.
    defp stream(conn, _source, _key, first, last, _size) when first > last, do: conn

    defp stream(conn, {name, ex_aws, etag} = source, key, first, last, size) do
      stop = min(first + size - 1, last)

      # Pinned to the `ETag` from the `HEAD`, so a replaced object cuts the
      # response short instead of mixing versions.
      read = [range: "bytes=#{first}-#{stop}"] ++ if(etag, do: [if_match: etag], else: [])

      with {:ok, %{body: body}} <-
             name |> ExAws.S3.get_object(key, read) |> ExAws.request(ex_aws),
           {:ok, conn} <- chunk(conn, body) do
        stream(conn, source, key, stop + 1, last, size)
      else
        # The client went away, which is normal for a seeking video.
        {:error, :closed} ->
          conn

        {:error, reason} ->
          Logger.warning(
            "AshQuick.Storage.S3.Proxy stopped sending #{inspect(key)} from " <>
              "#{inspect(name)} at byte #{first}: #{inspect(reason)}"
          )

          conn
      end
    end

    # `Plug.Head` turns a `HEAD` into a `GET`, but the adapter still knows the
    # real method. No body is read from the bucket for a `HEAD`.
    defp head_request?(%Elixir.Plug.Conn{method: "HEAD"}), do: true
    defp head_request?(%Elixir.Plug.Conn{adapter: {_adapter, %{method: "HEAD"}}}), do: true
    defp head_request?(_conn), do: false

    defp head(bucket, ex_aws, key) do
      case bucket |> ExAws.S3.head_object(key) |> ExAws.request(ex_aws) do
        {:ok, %{headers: headers}} ->
          headers = Map.new(headers, fn {name, value} -> {String.downcase(name), value} end)

          case Integer.parse(Map.get(headers, "content-length", "")) do
            {size, ""} when size >= 0 ->
              {:ok,
               %{
                 size: size,
                 etag: Map.get(headers, "etag"),
                 last_modified: Map.get(headers, "last-modified")
               }}

            _unsized ->
              {:error, :no_content_length}
          end

        {:error, {:http_error, 404, _response}} ->
          :not_found

        # S3 answers 403 for a missing key when the credentials cannot list the
        # bucket, so it is served as a 404. Wrong credentials answer 403 too, so
        # it is logged.
        {:error, {:http_error, 403, _response}} ->
          Logger.debug(
            "AshQuick.Storage.S3.Proxy was refused #{inspect(key)} by " <>
              "#{inspect(bucket)} (403), answering 404"
          )

          :not_found

        {:error, reason} ->
          {:error, reason}
      end
    end

    defp put_validators(conn, object) do
      Enum.reduce([{"etag", object.etag}, {"last-modified", object.last_modified}], conn, fn
        {_name, nil}, conn -> conn
        {name, value}, conn -> put_resp_header(conn, name, value)
      end)
    end

    defp fresh?(_conn, %{etag: nil}), do: false

    defp fresh?(conn, %{etag: etag}) do
      conn
      |> get_req_header("if-none-match")
      |> Enum.flat_map(&String.split(&1, ","))
      |> Enum.map(&String.trim/1)
      |> Enum.any?(&(&1 in [etag, "*", "W/" <> etag]))
    end

    # RFC 9110 single ranges: `bytes=first-last`, `bytes=first-` and
    # `bytes=-length`. Anything else gets the whole object.
    defp range(conn, %{size: size, etag: etag}) do
      case {get_req_header(conn, "range"), get_req_header(conn, "if-range")} do
        {["bytes=" <> spec], if_range} when if_range in [[], [etag]] ->
          parse_range(String.trim(spec), size)

        # An `If-Range` that does not match the object's `ETag` gets the whole
        # object, so the client cannot join two versions.
        _none ->
          :all
      end
    end

    defp parse_range(spec, size) do
      if String.contains?(spec, ",") do
        :all
      else
        case String.split(spec, "-", parts: 2) do
          ["", suffix] -> suffix_range(integer(suffix), size)
          [first, ""] -> bounded(integer(first), size - 1, size)
          [first, last] -> bounded(integer(first), integer(last), size)
          _malformed -> :all
        end
      end
    end

    defp suffix_range(nil, _size), do: :all
    defp suffix_range(0, _size), do: :unsatisfiable
    defp suffix_range(_length, 0), do: :unsatisfiable
    defp suffix_range(length, size), do: {max(size - length, 0), size - 1}

    defp bounded(nil, _last, _size), do: :all
    defp bounded(_first, nil, _size), do: :all
    defp bounded(first, _last, size) when first >= size, do: :unsatisfiable
    defp bounded(first, last, _size) when last < first, do: :all
    defp bounded(first, last, size), do: {first, min(last, size - 1)}

    defp integer(text) do
      case Integer.parse(text) do
        {value, ""} when value >= 0 -> value
        _other -> nil
      end
    end

    defp chunk_size(opts) do
      case Served.option(Proxy, opts, :chunk_size, @default_chunk_size) do
        size when is_integer(size) and size > 0 -> size
        _other -> @default_chunk_size
      end
    end
  end
end
