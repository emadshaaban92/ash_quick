defmodule AshQuick.PubSub.Filter do
  @moduledoc false
  # Decides whether AshQuick's update publication goes out. Every update
  # publishes, except a quiet one that changes nothing.
  #
  # Quiet is opt-in (`liveness quiet [...]`). An update that writes no attribute
  # may still have changed other records in a hook that this record's
  # calculations read, so skipping its broadcast by default could leave pages
  # stale.
  #
  # A quiet update still publishes when it is meaningful (see
  # `AshQuick.Bookkeeping.Meaningful`). On the atomic path every accepted input
  # is written, so a quiet atomic update that accepts any input publishes.
  #
  # Only the update publication AshQuick adds is filtered.

  alias AshQuick.Bookkeeping.Meaningful

  @doc false
  def publish?(%Ash.Notifier.Notification{
        resource: resource,
        changeset: %Ash.Changeset{} = changeset
      }) do
    changeset.action.name not in AshQuick.Info.quiet(resource) or
      Meaningful.meaningful?(changeset, List.wrap(AshQuick.Info.versioning_attribute(resource)))
  end

  def publish?(_notification), do: true

  @doc false
  # For a tenanted topic: as `publish?/1`, and only when the tenant can name a
  # topic (`AshQuick.Topics.nameable?/1`).
  def publish_tenanted?(notification),
    do: AshQuick.Topics.nameable?(notification) and publish?(notification)
end
