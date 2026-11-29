defmodule AshQuick.PubSub.Notice do
  @moduledoc """
  What AshQuick broadcasts for a write: which record, of which resource,
  and whether it was a create, an update or a destroy. Nothing else.

  It is the payload of every `%Phoenix.Socket.Broadcast{}` on the topics in
  `AshQuick.Topics`. A page that gets one reads the record again itself,
  with its own reader's actor, tenant and policies. So the page shows
  exactly what that reader may read.

  The broadcast holds no data that the read would have to protect. It does
  not hold the record, the changeset, the arguments or the actor. An
  `Ash.Notifier.Notification` holds all of these, and every subscriber on
  the topic would get them.

  A publication that a resource declares in its own `pub_sub` block is not
  changed, and sends what that block says.
  """

  @enforce_keys [:resource, :id, :type]
  defstruct [:resource, :id, :type]

  @type t :: %__MODULE__{
          resource: Ash.Resource.t(),
          id: term(),
          type: :create | :update | :destroy
        }

  @doc false
  # The `transform` on each publication `AshQuick.PubSub.Transformer` adds.
  def from_notification(%Ash.Notifier.Notification{
        resource: resource,
        data: data,
        action: action
      }) do
    %__MODULE__{resource: resource, id: data.id, type: action.type}
  end
end
