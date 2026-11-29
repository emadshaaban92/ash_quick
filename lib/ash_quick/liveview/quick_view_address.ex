defmodule AshQuick.LiveView.QuickView.Address do
  @moduledoc false
  # The URL a QuickView is served at: its route's base path, and the query
  # string corrected to what the page rendered.
  alias AshQuick.LiveView.URLParams

  def base_path!(socket, %URI{} = uri), do: route!(socket, uri).base_path

  # The route being served: its base path, its shape, and which shapes its base
  # path is served at. See `QuickView.route!/2`.
  def route!(socket, %URI{} = uri) do
    case Phoenix.Router.route_info(socket.router, "GET", uri.path, uri.host) do
      %{ash_quick: %{base_path: base_path, shape: shape}} ->
        %{
          base_path: base_path,
          shape: shape,
          served: AshQuick.LiveView.Router.served_shapes(socket.router, base_path)
        }

      _ ->
        raise """
        #{inspect(socket.view)} was reached at #{uri.path}, through a route that \
        carries no AshQuick metadata.

        QuickView routes must be declared with `quick_view/3`, which is what \
        pins the base path onto the route:

            import AshQuick.LiveView.Router

            quick_view "#{uri.path}", #{inspect(socket.view)}
        """
    end
  end

  # Public only because the generated `handle_params/3` calls it.
  #
  # Corrects the query string to what the page really rendered: a limit over the
  # ceiling, a page before the first, a filter that did not decode. It is done
  # at the first render.
  #
  # The values are read from `:params` on the socket, because the read can still
  # drop a filter after parsing. Every control already builds its path from
  # `:params`. Query keys `URLParams` does not know are dropped.
  #
  # Only the query is corrected, never the path. See `correctable_query?/2`.
  #
  # `/create` is the one shape with no path param, so the parsed params would
  # rebuild it as the index path. Its base is named here instead. Only when the
  # query names no action: `/products/create?action=quick_add` is left as it
  # came in.
  #
  # Skipped on a socket that already redirects, because `push_patch/2` raises
  # there. A host can patch from `after_handle_params/2`.
  def canonicalize_query(socket, %URI{} = uri, base_path, ash_action) do
    canonical_base =
      if socket.assigns.live_action == :create and
           is_nil(socket.assigns.params.action),
         do: uri.path,
         else: base_path

    canonical_path = URLParams.full_path(canonical_base, socket.assigns.params)

    if ash_action && is_nil(socket.redirected) &&
         correctable_query?(uri, canonical_path) do
      # `replace: true`, so Back goes to where the visitor came from.
      Phoenix.LiveView.push_patch(socket, to: canonical_path, replace: true)
    else
      socket
    end
  end

  # Whether `canonical_path` corrects `uri`'s query without moving the page.
  #
  # Public only because the generated `handle_params/3` calls it.
  #
  # The path from `full_path/2` can differ from the served one in two cases, and
  # then nothing is corrected:
  #
  #   * `?action=` is the only way to reach a second create-type action.
  #     `/products/create?action=quick_add` rebuilds as
  #     `/products?action=quick_add`, a different page.
  #   * A percent-encoded id comes back raw, so the paths never agree and the
  #     patch would repeat forever.
  #
  # The query is compared as decoded maps. `URLParams` holds `limit` and `page`
  # as integers and a query holds strings, so comparing raw params would loop.
  def correctable_query?(%URI{} = uri, canonical_path) when is_binary(canonical_path) do
    canonical = URI.parse(canonical_path)

    canonical.path == uri.path and
      URI.decode_query(uri.query || "") != URI.decode_query(canonical.query || "")
  end
end
