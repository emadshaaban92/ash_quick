defmodule AshQuick.Topics do
  @moduledoc """
  The PubSub topics AshQuick publishes on and subscribes to.

  Both sides of live updates build their topics here. A resource's
  publications are built from `prefix/1`, and a QuickView's subscriptions
  from `collection/2` and `record/3`, with the same tenant rules. So a page
  cannot listen on a topic the resource does not publish. A subscription to
  a topic nobody publishes shows no error: the page just never updates.

  The prefix is declared in the resource's `ash_quick.liveness` block, and
  defaults to its `short_name`.

  ## Tenants

  A multitenant resource publishes inside its tenant, on
  `"product:tenant:<t>"` and `"product:tenant:<t>:<id>"`. So a page hears
  only the writes of the tenant it reads in.

  `<t>` is the value the resource compares a reader's tenant with:

    * with `strategy :attribute`, the value of the tenant attribute
    * with `strategy :context`, the tenant itself (after `Ash.ToTenant`)

  A resource with `strategy :attribute` publishes on the attribute value of
  the record as written. So a write made without a tenant still reaches
  the tenant whose record it changed. A record moved to another tenant is
  announced in the new tenant only. A page in the old tenant that shows it
  is not told, and shows it until its next read.

  Some resources can be read across tenants: one that is `global? true`,
  or one with a read action whose `multitenancy` is `:allow_global`,
  `:bypass` or `:bypass_all`. Such a resource also publishes every write on
  the topics without a tenant. A page listens there when it reads across
  tenants: with no tenant, or through a `:bypass` or `:bypass_all` action.
  Such an action also listens there for the related records it loads,
  where their resource publishes there. A resource that nobody may read
  across tenants publishes nothing on the topics without a tenant.

  A tenant whose value contains the delimiter (`":"`) could be confused
  with another tenant's record topic. So it gets no topics: its writes are
  not published inside it, and its pages are not live.

  A resource with no `multitenancy` publishes only on the topics without a
  tenant, and the reader's tenant is not used.

  The message on these topics is an `AshQuick.PubSub.Notice`, never the
  record. See that module.
  """

  @tenant_segment "tenant"

  @doc """
  Whether this resource publishes at all.

  False for a resource without the `AshQuick` extension, and for one that
  has it with `enabled? false`. A resource sets that when it wants the
  extension without live updates, or when it has too many writes to
  broadcast.
  """
  def enabled?(resource) do
    AshQuick in Spark.extensions(resource) and
      Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :liveness], :enabled?, true)
  end

  @doc """
  The resource's topic prefix: `"product"`.

  It is the first segment of every topic the resource publishes, with or
  without a tenant. It names the resource in PubSub, so it must be unique
  across resources. Takes a resource or, while it compiles, its DSL state.
  """
  def prefix(resource) do
    Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :liveness], :prefix, nil) ||
      to_string(Ash.Resource.Info.short_name(resource))
  end

  @doc """
  The resource-wide topic a reader in `tenant` listens on: `"product"`, or
  `"product:tenant:<t>"` on a multitenant resource read in a tenant.

  Every create, update and destroy in that tenant is published here, except
  a quiet update that changes nothing. So a subscriber hears about every
  record it can read, including records it has never seen. A list listens
  here, and that is how it knows to offer a Reload.

  `tenant` is the tenant the reader reads in, as its scope holds it, or
  `nil` for a reader with none. The result is `nil` for a tenant whose
  value contains the delimiter, because it has no topic.
  """
  def collection(resource, tenant) do
    case tenant_value(resource, tenant) do
      nil -> prefix(resource)
      :unnamed -> nil
      value -> Enum.join([prefix(resource), @tenant_segment, value], delimiter())
    end
  end

  @doc """
  One record's topic for a reader in `tenant`: `"product:<id>"`, or
  `"product:tenant:<t>:<id>"` on a multitenant resource read in a tenant.

  The same changes are published here and on `collection/2`. A details page
  listens here, and so does a list, for the related records its rows show.
  They hear nothing about other records.
  """
  def record(resource, id, tenant) do
    case collection(resource, tenant) do
      nil -> nil
      collection -> "#{collection}#{delimiter()}#{id}"
    end
  end

  @doc """
  The delimiter between a topic's segments.

  It is the default of `Ash.Notifier.PubSub`, which publishes the topics.
  """
  def delimiter, do: ":"

  @doc false
  # The `Ash.Notifier.PubSub` template part for the tenant segment, or `nil`
  # without multitenancy. Takes a resource or DSL state.
  def tenant_template(resource) do
    case Ash.Resource.Info.multitenancy_strategy(resource) do
      :attribute -> Ash.Resource.Info.multitenancy_attribute(resource)
      :context -> :_tenant
      nil -> nil
    end
  end

  @doc false
  def tenant_segment, do: @tenant_segment

  @crossing [:allow_global, :bypass, :bypass_all]

  @doc false
  # Whether the resource can be read across tenants, so the bare topics are used
  # too. Takes a resource or DSL state.
  def publishes_bare?(resource) do
    is_nil(Ash.Resource.Info.multitenancy_strategy(resource)) or
      Ash.Resource.Info.multitenancy_global?(resource) or
      Enum.any?(Ash.Resource.Info.actions(resource), fn action ->
        action.type == :read and action.multitenancy in @crossing
      end)
  end

  @doc false
  # False only when the tenant value contains the delimiter. A `nil` tenant is
  # skipped by the template.
  def nameable?(%Ash.Notifier.Notification{resource: resource} = notification) do
    value =
      case tenant_template(resource) do
        nil -> nil
        :_tenant -> notification.changeset && notification.changeset.to_tenant
        attribute -> Map.get(notification.data, attribute)
      end

    is_nil(value) or not String.contains?(to_string(value), delimiter())
  end

  # The same value the publishing side renders, joined with `to_string/1`.
  defp tenant_value(_resource, nil), do: nil

  defp tenant_value(resource, tenant) do
    case Ash.Resource.Info.multitenancy_strategy(resource) do
      nil ->
        nil

      strategy ->
        to_tenant = Ash.ToTenant.to_tenant(tenant, resource)

        value =
          case strategy do
            :attribute ->
              {m, f, a} = Ash.Resource.Info.multitenancy_parse_attribute(resource)
              apply(m, f, [to_tenant | a])

            :context ->
              to_tenant
          end

        cond do
          is_nil(value) -> nil
          String.contains?(to_string(value), delimiter()) -> :unnamed
          true -> to_string(value)
        end
    end
  end
end
