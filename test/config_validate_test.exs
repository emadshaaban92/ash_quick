defmodule AshQuick.ConfigValidateTest.PhoneInput do
  @moduledoc false
  def render(assigns), do: assigns
end

defmodule AshQuick.ConfigValidateTest do
  @moduledoc """
  `AshQuick.Config.validate!/0` checks the whole `:ash_quick` environment, and
  `AshQuick.Supervisor` runs it before it starts anything.

  Not async: each test sets the application's configuration.
  """
  use ExUnit.Case, async: false

  alias AshQuick.Config

  setup do
    previous = Application.get_all_env(:ash_quick)

    on_exit(fn ->
      for {key, _value} <- Application.get_all_env(:ash_quick),
          do: Application.delete_env(:ash_quick, key)

      Application.put_all_env(ash_quick: previous)
    end)
  end

  defp put(key, value), do: Application.put_env(:ash_quick, key, value)

  defp refused(pattern), do: assert_raise(ArgumentError, pattern, &Config.validate!/0)

  test "accepts the suite's own configuration" do
    assert Config.validate!() == :ok
  end

  test "accepts every key with a value of its kind" do
    Application.put_all_env(
      ash_quick: [
        endpoint: nil,
        nav: nil,
        actor_assign: :current_account,
        check: [exempt: [linkless_route: ["/"]], gates: [{String, :require_user}, String]],
        locale: "ar",
        timezone: "Europe/London",
        timezones: ["Europe/London", "Asia/Tokyo"],
        error_translator: {String, :upcase},
        form_inputs: %{:string => AshQuick.ConfigValidateTest.PhoneInput, :integer => false},
        refetch_window: 0,
        export_max_rows: :infinity,
        export_retention: nil,
        pdf_renderer: String,
        impersonation_max_age: 60,
        client_ip: {:header, "x-real-ip"},
        versioning_ignored_attributes: [:last_synced_at],
        versioning_ignored_relationships: [:syncer]
      ]
    )

    assert Config.validate!() == :ok
  end

  test "refuses a key AshQuick does not know, by name" do
    put(:timezon, "Etc/UTC")
    refused(~r/config :ash_quick is not valid: unknown options \[:timezon\]/)
  end

  test "leaves a module's own settings alone" do
    put(AshQuick.Storage.Local, root: 1)
    put(Some.Host.Store, at: "/files")
    assert Config.validate!() == :ok
  end

  test "refuses a value of the wrong kind, by key" do
    for {key, bad} <- [
          actor_assign: "current_user",
          check: [gate: []],
          check: [gates: ["MyAppWeb.UserAuth"]],
          locale: :en,
          timezone: :utc,
          error_translator: String,
          refetch_window: "5s",
          s3_bucket: :bucket,
          s3_host: 443,
          impersonation_max_age: 0,
          versioning_ignored_attributes: "last_synced_at",
          versioning_ignored_relationships: ["syncer"]
        ] do
      previous = Application.fetch_env(:ash_quick, key)
      put(key, bad)

      refused(~r/config :ash_quick is not valid: .*#{inspect(key)}/s)

      case previous do
        {:ok, value} -> put(key, value)
        :error -> Application.delete_env(:ash_quick, key)
      end
    end
  end

  test "refuses a module that cannot be loaded" do
    for key <- [
          :endpoint,
          :nav,
          :actor_resource,
          :audit_resource,
          :saved_filter_resource,
          :gettext,
          :storage,
          :pdf_renderer
        ] do
      previous = Application.fetch_env(:ash_quick, key)
      put(key, No.Such.Module)

      refused(~r/#{inspect(key)} option: No.Such.Module is not a module that can be loaded/)

      case previous do
        {:ok, value} -> put(key, value)
        :error -> Application.delete_env(:ash_quick, key)
      end
    end
  end

  test "refuses a store of saved filters that lacks what AshQuick writes" do
    put(:saved_filter_resource, String)
    refused(~r/saved_filter_resource: names a store.*String is not an Ash resource/s)

    put(:saved_filter_resource, AshQuick.Test.Actor)
    refused(~r/AshQuick.Test.Actor has no `filter` attribute/)
  end

  test "refuses a zone the time zone database does not know" do
    put(:timezone, "America/New_Yrok")
    put(:timezones, :all)
    refused(~r/timezone: names "America\/New_Yrok"/)
  end

  test "refuses what a setting's own reader refuses" do
    for {key, bad, pattern} <- [
          {:timezones, ["Asia/Tokyo"], ~r/must hold the default zone/},
          {:gettext, AshQuick.Gettext, ~r/not AshQuick.Gettext/},
          {:export_max_rows, 0, ~r/:export_max_rows must be a positive integer/},
          {:export_retention, "1d", ~r/:export_retention must be a positive number/},
          {:client_ip, {:header, "forwarded"}, ~r/client_ip: \{:header, "forwarded"\}/},
          {:form_inputs, [], ~r/form_inputs: must be a map/},
          {:form_inputs, %{:string => No.Such.Input}, ~r/No.Such.Input .* defines no render\/1/s}
        ] do
      previous = Application.fetch_env(:ash_quick, key)
      put(key, bad)

      refused(pattern)

      case previous do
        {:ok, value} -> put(key, value)
        :error -> Application.delete_env(:ash_quick, key)
      end
    end
  end

  test "the supervisor does not start over a wrong setting" do
    start_supervised!({Phoenix.PubSub, name: AshQuick.ConfigValidateTest.PubSub})
    put(:export_max_rows, "many")

    assert {:error, {{%ArgumentError{message: message}, _stacktrace}, _child}} =
             start_supervised({AshQuick, pubsub_server: AshQuick.ConfigValidateTest.PubSub})

    assert message =~ ":export_max_rows must be a positive integer"
    assert Process.whereis(AshQuick.Supervisor) == nil
  end
end
