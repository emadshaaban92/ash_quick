defmodule AshQuick.ClientIp do
  @moduledoc """
  The client's address, read from the source that
  `config :ash_quick, client_ip: ...` names. See
  `AshQuick.Config.client_ip/0` for the three forms of the setting.

  There are two ways to read it. They give the same result for the same
  request:

    * `AshQuick.LiveView.Mount.connect_ip/1`, for a LiveView. The mount
      assigns it, and `AshQuick.LiveView.Mount.ip/1` reads it.
    * `from_conn/1`, for a controller or a plug that builds a scope from a
      `Plug.Conn`.

  A host that builds its controller scope from `conn.remote_ip` records a
  different address from its LiveViews once `:client_ip` names a header:
  the proxy's address in one, the client's in the other. Use `from_conn/1`
  so the two agree.

  Run `config_violations/1` in the host's tests. A wrong `:client_ip` only
  raises when something connects.
  """

  alias AshQuick.Config

  @typedoc """
  What an address is read from: the two `:connect_info` keys
  `AshQuick.LiveView.Mount` needs, in the shape
  `Phoenix.LiveView.get_connect_info/2` returns them. Each is `nil` when the
  endpoint does not give it.
  """
  @type info :: %{peer_data: map() | nil, x_headers: [{String.t(), String.t()}] | nil}

  @doc """
  The address `conn` came from, read the same way as for a LiveView's
  connection.

  The peer is `Plug.Conn.get_peer_data/1`, not `conn.remote_ip`. The headers
  are those that start with `x-`, because a LiveView gets only those. So a
  plug that rewrites `conn.remote_ip` does not change the result. Name the
  same source in `:client_ip`, so the controllers and the LiveViews agree.

  Raises as `resolve/1` does.
  """
  @spec from_conn(Plug.Conn.t()) :: String.t() | nil
  def from_conn(%Plug.Conn{} = conn) do
    resolve(%{peer_data: Plug.Conn.get_peer_data(conn), x_headers: x_headers(conn)})
  end

  @doc """
  The address from `info`, read as the configured `:client_ip` says.

  It is `nil` when the source `:client_ip` names has no address.

  Raises an `ArgumentError` when `:client_ip` is not one of the accepted
  forms, or when a `{module, function, args}` returns something other than
  `nil` or an IP address string.
  """
  @spec resolve(info()) :: String.t() | nil
  def resolve(info), do: resolve(Config.client_ip(), info)

  @doc """
  What is wrong with `source` as a `:client_ip` setting, as a list of
  sentences. The list is empty when nothing is wrong. `source` defaults to
  the configured value.

  AshQuick never calls this, and it has no application of its own to call
  it at boot. A bad value only raises when something connects. To find it
  before a deploy, assert in a test that the list is empty:

      test "the client IP source can be read" do
        assert AshQuick.ClientIp.config_violations() == []
      end

  Run that test with the configuration production uses. The test
  environment does not see a value that `runtime.exs` sets for production
  only.
  """
  @spec config_violations(term()) :: [String.t()]
  def config_violations(source \\ Config.client_ip())

  def config_violations(:peer), do: []

  def config_violations({:header, name}) when is_binary(name) do
    if x_header?(name), do: [], else: [unreadable_header(name)]
  end

  def config_violations({module, function, args})
      when is_atom(module) and is_atom(function) and is_list(args) do
    arity = length(args) + 1

    cond do
      not Code.ensure_loaded?(module) ->
        [
          "config :ash_quick, client_ip: names #{inspect(module)}, which is not a " <>
            "loadable module."
        ]

      not function_exported?(module, function, arity) ->
        [
          "config :ash_quick, client_ip: names #{inspect(module)}.#{function}/#{arity}, " <>
            "which is not exported. It is called with the connect info ahead of the " <>
            "#{length(args)} configured argument(s)."
        ]

      true ->
        []
    end
  end

  def config_violations(other), do: [unknown_form(other)]

  defp resolve(:peer, info), do: peer_ip(info)

  defp resolve({:header, configured}, info) when is_binary(configured) do
    if not x_header?(configured), do: raise(ArgumentError, unreadable_header(configured))

    header_ip(info, String.downcase(configured)) || peer_ip(info)
  end

  # A `nil` from the function is final. The peer address is not tried.
  defp resolve({module, function, args} = mfa, info)
       when is_atom(module) and is_atom(function) and is_list(args) do
    case apply(module, function, [info | args]) do
      nil -> nil
      address when is_binary(address) -> parse(address) || raise_bad_return(mfa, address)
      other -> raise_bad_return(mfa, other)
    end
  end

  defp resolve(other, _info), do: raise(ArgumentError, unknown_form(other))

  defp x_header?(name), do: name |> String.downcase() |> String.starts_with?("x-")

  defp unreadable_header(name) do
    "config :ash_quick, client_ip: {:header, #{inspect(name)}} names a header " <>
      "AshQuick can never read: Phoenix's :x_headers connect info holds only " <>
      "headers starting with \"x-\", so every connection would fall back to " <>
      "the peer address. Have the proxy set an x- header instead, or read the " <>
      "address yourself with a {module, function, args}."
  end

  defp unknown_form(other) do
    "config :ash_quick, client_ip: must be :peer, {:header, name} with name a " <>
      "string, or {module, function, args}; got: #{inspect(other)}"
  end

  defp raise_bad_return({module, function, args}, returned) do
    raise ArgumentError,
          "#{inspect(module)}.#{function}/#{length(args) + 1}, configured as " <>
            ":client_ip, must return nil or an IP address string; it returned: " <>
            inspect(returned)
  end

  # What `Phoenix.LiveView.get_connect_info/2` gives a LiveView for `:x_headers`.
  defp x_headers(conn) do
    for {name, _value} = header <- conn.req_headers, String.starts_with?(name, "x-"), do: header
  end

  # The last occurrence and its last entry were written by the nearest proxy.
  # Anything before them came from further away, the client included, so it is
  # not trusted.
  defp header_ip(%{x_headers: headers}, name) when is_list(headers) do
    case headers |> Enum.reverse() |> List.keyfind(name, 0) do
      {_name, value} -> value |> String.split(",") |> List.last() |> String.trim() |> parse()
      nil -> nil
    end
  end

  defp header_ip(_info, _name), do: nil

  # Parsed bytewise, so a value that is not UTF-8 is refused instead of crashing
  # the mount.
  defp parse(address) do
    case address |> :erlang.binary_to_list() |> :inet.parse_address() do
      {:ok, ip} -> format(ip)
      {:error, _reason} -> nil
    end
  end

  defp peer_ip(%{peer_data: %{address: address}}), do: format(address)
  defp peer_ip(_info), do: nil

  defp format(address), do: address |> :inet.ntoa() |> to_string()
end
