defmodule AshQuick.Config do
  @moduledoc """
  Reads AshQuick's configuration, which lives under the `:ash_quick` key:

      config :ash_quick,
        nav: MyAppWeb.Nav,
        timezone: "America/New_York"

  Set `:endpoint`, `:actor_resource`, `:audit_resource` and `:form_inputs`
  in `config.exs`, not `runtime.exs`. Resources and QuickViews read them
  while they compile.

  The whole configuration is checked when `AshQuick` starts in your
  supervision tree. A key AshQuick does not know, or a value it cannot use,
  stops the application from starting, with an error that names the key.
  See `validate!/0`.

  ## Options

  ### Application

  * `:endpoint` — Your `Phoenix.Endpoint`. AshQuick publishes resource
    notifications through it, signs impersonation tokens with its secret,
    and uses its PubSub server for `AshQuick.BrowserSessionPresence`.
    Without it, resources publish nothing and pages are not live.

  * `:nav` — A module that uses `AshQuick.Nav`. It declares the router, the
    access control, and the labels, icons and groups of the navigation.
    When `nil`, no navigation is shown.

  * `:actor_resource` — The resource the `inserted_by` and `updated_by`
    relationships point at. AshQuick also reads it to show who wrote a
    record. `nil` when the application records no actor.

  * `:actor_assign` — The assign that holds the signed-in actor at mount.
    `AshQuick.LiveView.Impersonation` reads it. Defaults to `:current_user`.

  * `:audit_resource` — The resource audit rows are written to, for every
    resource that names no store of its own. Audit is on by default, so a
    resource with no store does not compile.

  * `:saved_filter_resource` — The resource a reader's saved list filters
    are kept in. When `nil`, no list offers saved filters. See
    `AshQuick.SavedFilter.Store`.

  * `:check` — Options for `mix ash_quick.check`. See `AshQuick.Check`.
    * `exempt: [linkless_route: ["/"]]` leaves a finding you accept out of
      the report.
    * `gates: [{MyAppWeb.UserAuth, :require_user}]` names your own
      `on_mount` route gates.

  ### Language and time

  * `:gettext` — Your Gettext backend, such as `MyAppWeb.Gettext`. AshQuick
    looks up every string it shows there, in the `ash_quick` domain and in
    that backend's locale: its own text, field and action names, `label:`
    options, nav entries and groups, page titles, and the values of an enum
    or a `one_of` atom. Dates, times and money are formatted in the same
    locale. `mix ash_quick.gen.gettext` writes the template. When `nil`,
    everything is in English. See `AshQuick.Gettext` and `AshQuick.Labels`.

  * `:locale` — The locale an export is written in when the scope has none
    (`AshQuick.Scope.locale/1`). Defaults to `"en"`. Pages use the locale of
    the `:gettext` backend, which your application sets.

  * `:timezone` — The time zone timestamps are shown in when the reader's
    scope has none, such as `"America/New_York"`. Defaults to `"Etc/UTC"`.
    `AshQuick.Scope.timezone/1` reads a scope's own zone.

  * `:timezones` — The zones a reader may read and type timestamps in: a
    list that includes `:timezone`, or `:all`. Defaults to the `:timezone`
    alone, so every page uses that zone and forms offer no zone to pick.
    See `AshQuick.Timezones`.

  * `:error_translator` — A `{Module, :function}` that translates changeset
    errors, such as `{MyAppWeb.CoreComponents, :translate_error}`. The
    function gets `{msg, opts}` and returns a string. When `nil`, AshQuick
    fills the values into the message itself.

  ### Forms and lists

  * `:form_inputs` — The form input for every field of an Ash type: a map
    from a type to a module that implements `AshQuick.FormInput`, such as
    `%{MyApp.Types.Phone => MyAppWeb.PhoneInput}`. `false` in place of a
    module turns off AshQuick's own input for the type (the amount and
    currency inputs of an `AshMoney.Types.Money`). A NewType gets the input
    of the type under it, unless the map names the NewType. A QuickView's
    `form: [widgets: ...]` entry for a field wins. Defaults to `%{}`.

  * `:refetch_window` — The least time between two reloads of a QuickView,
    in milliseconds. Defaults to 5 seconds.

  * `:export_max_rows` — The most rows one Excel or CSV export may have. A
    bigger list is refused, with a message that asks for a narrower one.
    Defaults to 100,000. `:infinity` removes the limit.

  * `:export_retention` — How long an export is kept, in seconds, before
    `AshQuick.Storage.Sweeper` deletes it. Defaults to one day. `nil` keeps
    exports for ever. Only a storage that implements
    `c:AshQuick.Storage.delete_expired/3` is swept, as
    `AshQuick.Storage.Local` does. An export's download link lasts an hour,
    so a retention under 3600 seconds can delete a file whose link still
    works.

  ### Storage and printing

  * `:storage` — A module that implements `AshQuick.Storage`. Defaults to
    `AshQuick.Storage.S3`. `AshQuick.Storage.Local` keeps files on the
    server's disk, and has its own settings under
    `config :ash_quick, AshQuick.Storage.Local`.

  * `:s3_bucket` — The bucket `AshQuick.Storage.S3` uses for uploads,
    exports and prints.

  * `:s3_host` — The host `AshQuick.Storage.S3` builds public URLs with,
    over `https`, such as `"storage.googleapis.com"`. Set it when public
    files are served from another host than the one ExAws signs for. Left
    out, public URLs use the `:s3` scheme, host and port from
    `config :ex_aws`.

  * `:pdf_renderer` — A module that implements `AshQuick.PdfRenderer`. It
    turns a print template's output into a PDF. Defaults to
    `AshQuick.PdfRenderer.ChromicPDF`. A test suite without Chrome can name
    one that returns the template's HTML.

  ### Security

  * `:impersonation_max_age` — How long an impersonation token works, in
    seconds, and so how long an impersonation lasts. A tab that is still
    connected when the time runs out is ended then. Defaults to 12 hours.

  * `:client_ip` — Where `AshQuick.ClientIp` reads the address that audit
    rows and browser sessions record. It is read on every request, so it
    can be set in `runtime.exs`. See `client_ip/0` for the three forms.

  ### Versioning

  * `:versioning_ignored_attributes` and
    `:versioning_ignored_relationships` — More fields an update may change
    without bumping the optimistic lock, for bookkeeping of your own beyond
    AshQuick's four fields. Those four are not listed here. They come from
    each resource's `bookkeeping` declaration. Both default to `[]`.

    An update the resource lists in `liveness quiet` that changes only
    these fields is not published either. So leave an action that writes
    such a field out of `quiet` if a page shows the field.
  """

  @otp_app :ash_quick

  @schema NimbleOptions.new!(
            endpoint: [type: {:custom, __MODULE__, :loadable, []}],
            nav: [type: {:custom, __MODULE__, :loadable, []}],
            actor_resource: [type: {:custom, __MODULE__, :loadable, []}],
            actor_assign: [type: :atom],
            audit_resource: [type: {:custom, __MODULE__, :loadable, []}],
            saved_filter_resource: [type: {:custom, __MODULE__, :loadable, []}],
            check: [
              type: :keyword_list,
              keys: [
                exempt: [type: :keyword_list, keys: [*: [type: {:list, :any}]]],
                gates: [type: {:list, {:or, [:atom, {:tuple, [:atom, :any]}]}}]
              ]
            ],
            gettext: [type: {:custom, __MODULE__, :loadable, []}],
            locale: [type: :string],
            timezone: [type: :string],
            timezones: [type: :any],
            error_translator: [type: {:or, [{:tuple, [:atom, :atom]}, nil]}],
            form_inputs: [type: :any],
            refetch_window: [type: :non_neg_integer],
            export_max_rows: [type: :any],
            export_retention: [type: :any],
            storage: [type: {:custom, __MODULE__, :loadable, []}],
            s3_bucket: [type: {:or, [:string, nil]}],
            s3_host: [type: {:or, [:string, nil]}],
            pdf_renderer: [type: {:custom, __MODULE__, :loadable, []}],
            impersonation_max_age: [type: :pos_integer],
            client_ip: [type: :any],
            versioning_ignored_attributes: [type: {:list, :atom}],
            versioning_ignored_relationships: [type: {:list, :atom}]
          )

  @doc """
  Checks everything under `config :ash_quick` and returns `:ok`.

  Raises `ArgumentError` for:

    * a key AshQuick does not know, such as a misspelled one. A key that is
      a module name is not checked. It holds that module's own settings,
      such as `config :ash_quick, AshQuick.Storage.Local`.
    * a value of the wrong kind, such as a string for
      `:impersonation_max_age`.
    * a module that cannot be loaded, for `:endpoint`, `:nav`,
      `:actor_resource`, `:audit_resource`, `:saved_filter_resource`,
      `:gettext`, `:storage` and `:pdf_renderer`.
    * a `:saved_filter_resource` without an attribute or an action that
      `AshQuick.SavedFilter.Store` lists.
    * a `:timezone` the time zone database does not know.
    * a `:timezones`, `:gettext`, `:export_max_rows`, `:export_retention`,
      `:client_ip` or `:form_inputs` its own reader refuses.

  `AshQuick` calls it when it starts in your supervision tree, so a wrong
  setting stops the application from starting. It reads the configuration
  of the running environment, and so sees what `runtime.exs` sets.
  """
  def validate! do
    settings =
      Enum.reject(Application.get_all_env(@otp_app), fn {key, _value} -> module_name?(key) end)

    case NimbleOptions.validate(settings, @schema) do
      {:ok, _settings} ->
        :ok

      {:error, %NimbleOptions.ValidationError{} = error} ->
        raise ArgumentError, "config :ash_quick is not valid: " <> Exception.message(error)
    end

    known_timezone!()
    timezones()
    gettext()
    export_max_rows()
    export_retention()

    case AshQuick.ClientIp.config_violations() do
      [] -> :ok
      violations -> raise ArgumentError, Enum.join(violations, "\n")
    end

    AshQuick.FormInput.validate_config!()
    saved_filter_store!()
  end

  defp saved_filter_store! do
    with store when not is_nil(store) <- saved_filter_resource(),
         [_ | _] = violations <- AshQuick.SavedFilter.Store.violations(store) do
      raise ArgumentError,
            "config :ash_quick, saved_filter_resource: names a store that cannot keep " <>
              "saved filters (see AshQuick.SavedFilter.Store):\n" <>
              Enum.map_join(violations, "\n", &"  * #{&1}")
    else
      _usable -> :ok
    end
  end

  defp module_name?(key), do: key |> Atom.to_string() |> String.starts_with?("Elixir.")

  # Pages shift every timestamp into this zone, so one the database does not
  # know would raise on each page.
  defp known_timezone! do
    if not AshQuick.Timezones.known?(timezone()) do
      raise ArgumentError,
            "config :ash_quick, timezone: names #{inspect(timezone())}, which the time " <>
              "zone database (#{inspect(Calendar.get_time_zone_database())}) does not know. " <>
              "Elixir's own database knows only \"Etc/UTC\": set " <>
              "config :elixir, :time_zone_database for any other zone"
    end
  end

  @doc false
  def loadable(module) when is_atom(module) do
    if is_nil(module) or Code.ensure_loaded?(module),
      do: {:ok, module},
      else: {:error, "#{inspect(module)} is not a module that can be loaded"}
  end

  def loadable(other), do: {:error, "expected a module, got: #{inspect(other)}"}

  @doc """
  Returns the configured `AshQuick.Nav` module, or `nil` if not configured.
  """
  def nav do
    get(:nav)
  end

  @doc """
  The findings `mix ash_quick.check` does not report, as
  `[check_name: [subject]]`. Defaults to `[]`.

  `AshQuick.Check` says what a subject is for each check.
  """
  def check_exemptions do
    :check |> get([]) |> Keyword.get(:exempt, [])
  end

  @doc """
  Returns your own route gates, from `config :ash_quick, check: [gates: ...]`.

  `mix ash_quick.check` accepts these `on_mount` stages as a gate on a
  QuickView, as well as `AshQuick.LiveView.RouteGate`. Defaults to `[]`.
  """
  def check_gates do
    :check |> get([]) |> Keyword.get(:gates, [])
  end

  @doc """
  Returns the configured default time zone. Defaults to `"Etc/UTC"`.
  """
  def timezone do
    get(:timezone, "Etc/UTC")
  end

  @doc """
  Returns the zones a reader may read timestamps in: the configured list, or
  `:all`. Defaults to `[timezone()]`.

  Raises when the list does not include `timezone/0`. A reader whose own zone
  is not allowed gets that one.
  """
  def timezones do
    case get(:timezones) do
      nil ->
        [timezone()]

      :all ->
        :all

      [_ | _] = zones ->
        if timezone() in zones do
          zones
        else
          raise ArgumentError,
                "config :ash_quick, timezones: must hold the default zone, " <>
                  "config :ash_quick, timezone: (#{inspect(timezone())}), " <>
                  "which a reader whose own zone is not allowed reads timestamps in"
        end

      other ->
        raise ArgumentError,
              "config :ash_quick, timezones: takes a list of zones or :all, got: " <>
                inspect(other)
    end
  end

  @doc """
  Returns the configured default locale. Defaults to `"en"`.

  It is used for a scope that has no locale of its own. See
  `AshQuick.Scope.locale/1`.
  """
  def locale do
    get(:locale, "en")
  end

  @doc """
  Returns the configured endpoint, or `nil` when there is none.

  AshQuick publishes resource notifications through it, signs impersonation
  tokens with its secret, and uses its PubSub server for
  `AshQuick.BrowserSessionPresence`. Without it, resources publish nothing.

  Set it in `config.exs`. Resources build their publications from it while
  they compile, so a value set only in `runtime.exs` would leave the pages
  not live. A release whose value differs from the compiled one refuses to
  boot.
  """
  @endpoint Application.compile_env(@otp_app, :endpoint)

  def endpoint do
    get(:endpoint, @endpoint)
  end

  @doc """
  Returns the least time between two reloads of a QuickView, in
  milliseconds.

  Defaults to 5 seconds. A view changes it with
  `liveness_options: [refetch_window: ...]`.
  """
  def refetch_window do
    get(:refetch_window, :timer.seconds(5))
  end

  @doc """
  The most rows one export may have, or `:infinity`. Defaults to 100,000.

  An export reads the whole list. Without a limit, one click on a large
  table would hold a database connection and a temporary file for as long as
  the table takes to read.
  """
  def export_max_rows do
    case get(:export_max_rows, 100_000) do
      :infinity ->
        :infinity

      max when is_integer(max) and max > 0 ->
        max

      other ->
        raise ArgumentError,
              "config :ash_quick, :export_max_rows must be a positive integer or :infinity, " <>
                "got: #{inspect(other)}"
    end
  end

  @doc """
  How long an export is kept, in seconds, or `nil` to keep every one.
  Defaults to one day. See `AshQuick.Storage.Sweeper`.
  """
  def export_retention do
    case get(:export_retention, 86_400) do
      nil ->
        nil

      seconds when is_integer(seconds) and seconds > 0 ->
        seconds

      other ->
        raise ArgumentError,
              "config :ash_quick, :export_retention must be a positive number of seconds " <>
                "or nil, got: #{inspect(other)}"
    end
  end

  @doc """
  Where the client's IP address is read from. Defaults to `:peer`.

  `AshQuick.ClientIp` reads the address on every request, for a LiveView
  and for a controller. Audit rows and browser sessions record it. The
  setting is read at runtime, so `runtime.exs` can set it. It takes one of
  three forms:

    * `:peer` — the address of the connection's peer, or `nil` when there is
      none.

    * `{:header, name}` — the header `name`, in lower case. If the header
      appears more than once, the last one is read. If its value is a
      comma-separated list, the last entry is read. A header that is
      missing, empty or not an IP gives the peer address instead. `name`
      must start with `x-`, because Phoenix passes a LiveView no other
      headers. Any other name raises `ArgumentError`.

    * `{module, function, args}` — called as
      `apply(module, function, [info | args])`. `info` is
      `%{peer_data: ..., x_headers: ...}`, in the shape
      `Phoenix.LiveView.get_connect_info/2` returns. Either is `nil` when
      the endpoint does not offer it. The function returns an IP address
      string that `:inet.parse_address/1` accepts, or `nil` for no address.
      Anything else raises `ArgumentError`. A `nil` is not replaced by the
      peer address.

  Any other value stops the application from starting (`validate!/0`).

  **Name a header only when nothing but your proxy can reach the app.**
  Anyone who can reach the app can set the header to any address, and their
  audit rows then record it. Let the proxy work out the real client and
  overwrite the header with it:

      config :ash_quick, client_ip: {:header, "x-real-ip"}

  See `AshQuick.LiveView.Mount`.
  """
  def client_ip do
    get(:client_ip, :peer)
  end

  @doc """
  Formats a `DateTime` or `NaiveDateTime` for display.

  A `DateTime` is shifted to `timezone` first. That is the configured zone
  unless one is given, and a page passes the reader's
  (`AshQuick.Scope.timezone/1`). A zone the time zone database does not know
  is treated as the configured one. A `NaiveDateTime` has no zone, so it is
  formatted as it is. `nil` gives `""`.

  With Localize loaded, the value is formatted by `Localize.DateTime` in the
  reader's locale (`AshQuick.Locale.current/0`). Without it, or for a locale
  Localize does not know, `Calendar.strftime/2` is used.

      iex> AshQuick.Config.format_datetime(nil)
      ""
  """
  def format_datetime(value, timezone \\ timezone())

  def format_datetime(nil, _timezone), do: ""

  def format_datetime(%DateTime{} = value, timezone) do
    value |> shift(timezone) |> localize_datetime()
  end

  def format_datetime(%NaiveDateTime{} = value, _timezone), do: localize_datetime(value)

  defp localize_datetime(value) do
    localized(Localize.DateTime, value, [], fn ->
      Calendar.strftime(value, "%Y-%m-%d %H:%M:%S")
    end)
  end

  @doc """
  Formats a `Time`, or the time-of-day part of a `DateTime`, for display.

  A `DateTime` is shifted to the `:timezone` option first, as in
  `format_datetime/2`. A `Time` has no zone, so it is formatted as it is.
  `nil` gives `""`.

  The default is a short time, such as `"9:32 PM"`. Pass `format: :medium`
  to show seconds too.

      iex> AshQuick.Config.format_time(nil)
      ""
  """
  def format_time(value, opts \\ [])

  def format_time(nil, _opts), do: ""

  def format_time(%DateTime{} = value, opts) do
    value |> shift(Keyword.get_lazy(opts, :timezone, &timezone/0)) |> localize_time(opts)
  end

  def format_time(%Time{} = value, opts), do: localize_time(value, opts)

  defp localize_time(value, opts) do
    format = Keyword.get(opts, :format, :short)

    localized(Localize.Time, value, [format: format], fn ->
      Calendar.strftime(value, strftime_time_format(format))
    end)
  end

  defp strftime_time_format(:short), do: "%H:%M"
  defp strftime_time_format(_), do: "%H:%M:%S"

  @doc """
  Formats a `Date` for display.

  With Localize loaded, the value is formatted by `Localize.Date` in the
  reader's locale. Without it, or for a locale Localize does not know,
  `Calendar.strftime/2` is used. `nil` gives `""`.

      iex> AshQuick.Config.format_date(nil)
      ""
  """
  def format_date(nil), do: ""

  def format_date(%Date{} = value) do
    localized(Localize.Date, value, [], fn -> Calendar.strftime(value, "%Y-%m-%d") end)
  end

  @doc """
  Formats a `Money` for display in the reader's locale
  (`AshQuick.Locale.current/0`): its digits, its separators and the place of
  the currency. For a locale Localize cannot parse, the result is `Money`'s
  own `to_string/1`.
  """
  def format_money(%{__struct__: Money} = value) do
    localized(Money, value, [], fn -> to_string(value) end)
  end

  @doc """
  Formats a number for display in the reader's locale
  (`AshQuick.Locale.current/0`): its digit grouping, its decimal separator
  and its digits.

  Every digit after the decimal point is kept. A decimal keeps its scale, so
  `10.50` shows two places, and a float shows its shortest form.

  Without Localize, or for a locale Localize has no data for or cannot
  parse, the number is shown as Elixir prints it. English grouping would
  mislead such a reader: `1,234.5` can be read as a number near one.
  """
  def format_number(value) when is_integer(value) do
    number(value, [fractional_digits: 0], fn -> Integer.to_string(value) end)
  end

  def format_number(value) when is_float(value),
    do: format_decimal(Decimal.from_float(value), fn -> Float.to_string(value) end)

  def format_number(%Decimal{} = value),
    do: format_decimal(value, fn -> Decimal.to_string(value, :normal) end)

  defp format_decimal(%Decimal{coef: coef} = value, fallback) when is_integer(coef) do
    number(value, [fractional_digits: max(-value.exp, 0)], fallback)
  end

  # Infinity and NaN, which have no digits to group.
  defp format_decimal(_value, fallback), do: fallback.()

  defp number(value, opts, fallback) do
    if number_data?(AshQuick.Locale.current()),
      do: localized(Localize.Number, value, opts, fallback),
      else: fallback.()
  end

  # Whether Localize has data for the locale itself.
  # `Localize.Locale.data_locale_id/1` names the locale whose data was loaded
  # instead: a parent, or `:en`.
  defp number_data?(locale) do
    with true <- Code.ensure_loaded?(Localize),
         {:ok, tag} <- Localize.validate_locale(locale) do
      data_language = tag |> Localize.Locale.data_locale_id() |> language()
      data_language == language(tag.language)
    else
      _no_localize -> false
    end
  rescue
    _cannot_load -> false
  end

  defp language(locale_id), do: locale_id |> to_string() |> String.split("-") |> hd()

  # Localize has its own locale that nothing sets, so the reader's is passed. A
  # locale it cannot parse is an error and is treated as no Localize.
  defp localized(module, value, opts, fallback) do
    with true <- Code.ensure_loaded?(module),
         {:ok, string} <- module.to_string(value, [locale: AshQuick.Locale.current()] ++ opts) do
      string
    else
      _no_localize -> fallback.()
    end
  end

  @doc """
  Returns the current time in `timezone`, or in the configured zone when
  none is given.

  Exports and prints use it for their file names.
  """
  def now_in_timezone(timezone \\ timezone()) do
    shift(DateTime.utc_now(), timezone)
  end

  # A zone the time zone database does not know falls back to the configured
  # one.
  defp shift(datetime, timezone) when is_binary(timezone) do
    case DateTime.shift_zone(datetime, timezone) do
      {:ok, shifted} -> shifted
      {:error, _} -> DateTime.shift_zone!(datetime, timezone())
    end
  end

  defp shift(datetime, _no_zone), do: DateTime.shift_zone!(datetime, timezone())

  @doc """
  Returns the configured `AshQuick.Storage` module. Defaults to
  `AshQuick.Storage.S3`.
  """
  def storage do
    get(:storage, AshQuick.Storage.S3)
  end

  @doc """
  Returns the configured `AshQuick.PdfRenderer`. Defaults to
  `AshQuick.PdfRenderer.ChromicPDF`.
  """
  def pdf_renderer do
    get(:pdf_renderer, AshQuick.PdfRenderer.ChromicPDF)
  end

  @doc """
  Returns the configured S3 bucket name.
  """
  def s3_bucket do
    get(:s3_bucket)
  end

  @doc """
  Returns the configured S3 host, or `nil` when there is none.
  """
  def s3_host do
    get(:s3_host)
  end

  @doc """
  Returns the configured Gettext backend, or `nil` when there is none.

  Raises when it is `AshQuick.Gettext`, which only forwards to your backend.
  """
  def gettext do
    case get(:gettext) do
      AshQuick.Gettext ->
        # It forwards every lookup to this backend, so it would loop forever.
        raise ArgumentError,
              "config :ash_quick, gettext: names the host's own Gettext backend " <>
                "(e.g. MyAppWeb.Gettext), not AshQuick.Gettext, which forwards to it"

      backend ->
        backend
    end
  end

  @doc """
  Returns the configured error translator, a `{Module, :function}` tuple, or
  `nil` for the default.
  """
  def error_translator do
    get(:error_translator)
  end

  @doc """
  The resource that `belongs_to :inserted_by` and `belongs_to :updated_by`
  point at, or `nil` when none is configured.

  AshQuick also loads the actor through it to show who wrote a record. The
  actor's domain is read from the resource, so there is no setting for it.

  Set it in `config.exs`. Resources build these relationships from it while
  they compile, and pages read it again at runtime, so the two must agree.
  A release whose value differs from the compiled one refuses to boot.
  """
  @actor_resource Application.compile_env(@otp_app, :actor_resource)

  def actor_resource do
    get(:actor_resource, @actor_resource)
  end

  @doc """
  The attributes an update to `resource` may change without bumping its
  optimistic lock.

  These are the resource's own bookkeeping attributes (its timestamps and
  the source attributes of its actor relationships), plus the ones the
  `:versioning_ignored_attributes` config adds, such as a `:last_synced_at`
  of your own. An update that changes only these does not count as a change
  for the lock. See "Versioning" in `AshQuick`.

  The same list decides what a quiet update publishes. An update the
  resource lists in `liveness quiet` that changes only these is not
  published. So leave an action that writes one of them out of `quiet` if a
  page shows it.
  """
  def versioning_ignored_attributes(resource) do
    AshQuick.Info.timestamp_fields(resource) ++
      AshQuick.Info.actor_attributes(resource) ++
      get(:versioning_ignored_attributes, [])
  end

  @doc """
  The relationships an update to `resource` may change without bumping its
  optimistic lock.

  These are the resource's actor relationships, plus the ones the
  `:versioning_ignored_relationships` config adds. See
  `versioning_ignored_attributes/1` for the attributes.
  """
  def versioning_ignored_relationships(resource) do
    AshQuick.Info.actor_fields(resource) ++ get(:versioning_ignored_relationships, [])
  end

  @doc """
  The resource audit rows are written to, or `nil` when none is configured.

  It is the default for `audit do store ... end`, and
  `mix igniter.install ash_quick` generates one. Set it in `config.exs`: it
  is read while resources compile, to check that each audited resource has a
  store.
  """
  def audit_resource do
    get(:audit_resource)
  end

  @doc """
  The resource saved list filters are kept in, or `nil` when none is
  configured. See `AshQuick.SavedFilter.Store`.
  """
  def saved_filter_resource do
    get(:saved_filter_resource)
  end

  @doc """
  How long an impersonation token works, in seconds. Defaults to 12 hours.

      iex> AshQuick.Config.impersonation_max_age()
      43200
  """
  def impersonation_max_age do
    get(:impersonation_max_age, 60 * 60 * 12)
  end

  @doc """
  The assign that holds the signed-in actor at mount. Defaults to
  `:current_user`, the name AshAuthentication uses.

  `AshQuick.LiveView.Impersonation` reads it, because it runs before the
  application builds its scope.
  """
  def actor_assign do
    get(:actor_assign, :current_user)
  end

  @doc """
  The export formats the installed dependencies support, in the order of
  the Export menu: `:xlsx` with `Exceed`, `:csv` with `NimbleCSV`.
  """
  def export_formats do
    for {format, library} <- [xlsx: Exceed, csv: NimbleCSV],
        Code.ensure_loaded?(library),
        do: format
  end

  @doc """
  Returns `true` if at least one export format is available. See
  `export_formats/0`.
  """
  def exports_enabled?, do: export_formats() != []

  @doc """
  Returns `true` if a print can be rendered: a `:pdf_renderer` of your own
  is configured, or `ChromicPDF` is installed for the default one.
  """
  def print_enabled? do
    pdf_renderer() != AshQuick.PdfRenderer.ChromicPDF or Code.ensure_loaded?(ChromicPDF)
  end

  defp get(key, default \\ nil) do
    Application.get_env(@otp_app, key, default)
  end
end
