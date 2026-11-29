defmodule AshQuick.PubSub.Transformer do
  @moduledoc false
  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer

  @types [:create, :update, :destroy]

  @impl true
  def after?(_), do: true

  @impl true
  def transform(dsl_state) do
    if publish?(dsl_state) do
      {:ok, dsl_state |> put_options() |> put_publications() |> put_notifier()}
    else
      {:ok, dsl_state}
    end
  end

  defp publish?(dsl_state) do
    AshQuick.Config.endpoint() &&
      Transformer.get_option(dsl_state, [:ash_quick, :liveness], :enabled?, true)
  end

  # The resource's own `pub_sub` options are kept. Only the prefix is set by
  # AshQuick, because subscribers derive it from `AshQuick.Topics`.
  defp put_options(dsl_state) do
    dsl_state
    |> set_default([:pub_sub], :module, AshQuick.Config.endpoint())
    |> set_default([:pub_sub], :broadcast_type, :notification)
    |> set_default([:pub_sub], :delimiter, AshQuick.Topics.delimiter())
    |> Transformer.set_option([:pub_sub], :prefix, AshQuick.Topics.prefix(dsl_state))
  end

  defp set_default(dsl_state, path, option, value) do
    case Transformer.get_option(dsl_state, path, option) do
      nil -> Transformer.set_option(dsl_state, path, option, value)
      _ -> dsl_state
    end
  end

  # Always added, even when the resource declares its own publication for the
  # same type.
  #
  # `[[:id, nil]]` publishes both `"product:<id>"` and the bare `"product"`.
  #
  # A multitenant resource publishes inside its tenant, `["tenant", <tenant>,
  # [:id, nil]]`, and also on the bare topics when it can be read across
  # tenants. See `AshQuick.Topics`. `previous_values?` is not used: it needs the
  # original row, which an atomic update does not read.
  #
  # Each publication sends an `AshQuick.PubSub.Notice`, not the notification,
  # because the record, changeset and actor are not for every subscriber.
  #
  # The update publication uses `AshQuick.PubSub.Filter`.
  defp put_publications(dsl_state) do
    for type <- @types, {topic, filter} <- topics(dsl_state), reduce: dsl_state do
      dsl_state ->
        {:ok, publication} =
          Transformer.build_entity(
            Ash.Notifier.PubSub,
            [:pub_sub],
            :publish_all,
            [type: type, transform: &AshQuick.PubSub.Notice.from_notification/1] ++
              topic ++ filter(type, filter)
          )

        Transformer.add_entity(dsl_state, [:pub_sub], publication, type: :append)
    end
  end

  defp topics(dsl_state) do
    bare = {[topic: [[:id, nil]]], :bare}

    case AshQuick.Topics.tenant_template(dsl_state) do
      nil ->
        [bare]

      tenant ->
        tenanted = {[topic: [AshQuick.Topics.tenant_segment(), tenant, [:id, nil]]], :tenanted}

        if AshQuick.Topics.publishes_bare?(dsl_state),
          do: [tenanted, bare],
          else: [tenanted]
    end
  end

  # A tenanted publication also refuses a tenant value that contains the
  # delimiter, which would land on another tenant's topic.
  defp filter(:update, :bare), do: [filter: &AshQuick.PubSub.Filter.publish?/1]
  defp filter(:update, :tenanted), do: [filter: &AshQuick.PubSub.Filter.publish_tenanted?/1]
  defp filter(_type, :tenanted), do: [filter: &AshQuick.Topics.nameable?/1]
  defp filter(_type, :bare), do: []

  # A transformer cannot add to `notifiers:`, but
  # `Ash.Resource.Info.notifiers/1` also reads the persisted
  # `:simple_notifiers`.
  defp put_notifier(dsl_state) do
    notifiers = Transformer.get_persisted(dsl_state, :simple_notifiers, [])

    if Ash.Notifier.PubSub in notifiers or
         Ash.Notifier.PubSub in Transformer.get_persisted(dsl_state, :notifiers, []) do
      dsl_state
    else
      Transformer.persist(dsl_state, :simple_notifiers, [Ash.Notifier.PubSub | notifiers])
    end
  end
end
