defmodule AshQuick.LiveView.QuickView.Resolve do
  @moduledoc false
  # Resolves a URL to the params a page renders from and its action, or to no
  # action when the URL names one the page cannot serve.
  alias Ash.Resource.Actions
  alias AshQuick.LiveView.URLParams
  alias AshQuick.LiveView.QuickView.Options

  def resolve(url_params, %Options{} = options, %{shape: shape, served: served}) do
    params =
      url_params
      |> URLParams.from_url_params()
      |> params_for_shape(shape)

    action_name = action_from_params(params, options, shape)

    action =
      if reachable?(options, action_name),
        do: resolved_action(options.resource, action_name, params)

    action = if action && served?(action, params, served), do: action

    params =
      params
      |> paginate(action, options)
      |> URLParams.allow_sort(options.list_sortable)

    {params, action}
  end

  def resolve_parent(%Options{} = options, action_name, params) do
    if reachable?(options, action_name),
      do: resolved_action(options.resource, action_name, params)
  end

  # Every page takes its page size from a list: a list page from its own action,
  # a record or create page from the default list it links back to.
  defp paginate(%URLParams{id: nil} = params, %Actions.Read{get?: false} = action, _options),
    do: size_by(params, action)

  defp paginate(params, _action, %Options{} = options),
    do: size_by(params, Ash.Resource.Info.action(options.resource, options.list_default_action))

  # The page behind a modal is sized only when it is a list.
  def apply_pagination(%URLParams{id: nil} = params, action), do: size_by(params, action)
  def apply_pagination(params, _action), do: params

  # A list uses its action's `default_limit` unless the URL sets one, up to
  # `max_page_size`. See `URLParams.apply_pagination/2`.
  defp size_by(params, %Actions.Read{pagination: %{} = pagination}),
    do: URLParams.apply_pagination(params, pagination)

  defp size_by(params, _action), do: params

  # A URL only reaches public actions. See
  # `AshQuick.LiveView.Utils.record_actions/1`. The page's own default actions
  # are the exception, because the host named them in code.
  defp reachable?(%Options{} = options, action_name) do
    action_name in [options.list_default_action, options.details_default_action] or
      AshQuick.LiveView.Utils.public_action?(options.resource, action_name)
  end

  # Path and query params arrive merged, so only the route's `:shape` says where
  # an `id` or `action` came from.
  #
  # The id must come from the path. `?action=` is read only when there is no id:
  # a second list or create has no path segment. Anything else is dropped, which
  # also removes it from the corrected URL.
  defp params_for_shape(%URLParams{} = params, shape) when shape in [:index, :create],
    do: %URLParams{params | id: nil}

  defp params_for_shape(%URLParams{} = params, :show), do: %URLParams{params | action: nil}

  defp params_for_shape(%URLParams{} = params, :action), do: params

  # Whether a route is served for the page `action` renders. `?action=` on a
  # path without an id names a list or a create, and each needs its route: a
  # base path routed `except: [:create]` opens no create form.
  #
  # A read under an id is not tied to `:show`, because `/:id/:action` serves
  # every action.
  defp served?(%Actions.Read{}, %URLParams{id: nil}, served), do: :index in served
  defp served?(%Actions.Create{}, _params, served), do: :create in served
  defp served?(_action, _params, _served), do: true

  # Mirrors the combinations `QuickView.Page.do_handle_params/4` serves. Any
  # other pairing of shape and action resolves to no action. The list's read
  # must also pass `Lookup.Contract`.
  defp resolved_action(resource, action_name, %URLParams{id: nil}) do
    case Ash.Resource.Info.action(resource, action_name) do
      %Actions.Read{get?: false} = action -> if listable?(resource, action), do: action
      %Actions.Create{} = action -> action
      _ -> nil
    end
  end

  defp resolved_action(resource, action_name, %URLParams{}) do
    case Ash.Resource.Info.action(resource, action_name) do
      %Actions.Read{} = action -> action
      %Actions.Update{} = action -> action
      %Actions.Destroy{} = action -> action
      _ -> nil
    end
  end

  defp listable?(resource, %Actions.Read{} = action) do
    AshQuick.Lookup.Contract.check(
      resource,
      action.name,
      AshQuick.Info.lookup_search_argument(resource)
    ) == :ok
  end

  def action_from_params(%URLParams{action: action}, _config, _shape)
      when not is_nil(action) do
    action
  end

  # `/create` names its action by its shape. Any other shape without an action
  # uses the page's default.
  def action_from_params(%URLParams{id: nil}, _config, :create), do: :create

  def action_from_params(%URLParams{id: nil}, %Options{} = options, _shape) do
    options.list_default_action
  end

  def action_from_params(%URLParams{action: nil, id: id}, %Options{} = options, _shape)
      when not is_nil(id) do
    options.details_default_action
  end
end
