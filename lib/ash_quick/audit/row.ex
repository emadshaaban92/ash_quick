defmodule AshQuick.Audit.Row do
  @moduledoc false
  # Builds the audit row for one `{subject, record, changes}`. The subject is a
  # write's changeset or an audited read's query. A read has empty `attributes`
  # and `changes`.
  #
  # `changes` is the one field a store may lack, so it is not in `fields/0` and
  # is left out of the row unless the store has the column. `Ash.bulk_create`
  # refuses an input the action does not take, so the key must be absent, not
  # nil.

  alias AshQuick.Audit.Declaration
  alias AshQuick.Audit.Expression
  alias AshQuick.Audit.Redaction

  # The marker Ash itself uses for a hidden value (`Ash.Helpers.redact/1`).
  @redacted "**redacted**"

  @fields [
    :resource_name,
    :resource_id,
    :action_type,
    :action_name,
    :attributes,
    :arguments,
    :context,
    :actor_id,
    :real_actor_id,
    :ip,
    :tenant
  ]

  def fields, do: @fields

  def build({%struct{} = subject, record, changes}, actor)
      when struct in [Ash.Changeset, Ash.Query] do
    actor_id = actor_id(subject, actor)

    %{
      resource_name: Ash.Resource.Info.short_name(subject.resource),
      resource_id: resource_id(record.id),
      action_type: subject.action.type,
      action_name: subject.action.name,
      attributes: storable(attributes(subject)),
      arguments: storable(subject.arguments),
      context: context(subject),
      actor_id: actor_id,
      # Equal to `actor_id` unless someone is impersonating.
      real_actor_id: id(AshQuick.Scope.real_actor(subject)) || actor_id,
      ip: AshQuick.Scope.ip(subject),
      tenant: subject.tenant
    }
    |> put_changes(subject, changes)
  end

  defp attributes(%Ash.Changeset{attributes: attributes}), do: attributes
  defp attributes(%Ash.Query{}), do: %{}

  # Stored as text, so a `:string` column takes integer keys and UUIDs alike.
  defp resource_id(nil), do: nil
  defp resource_id(id) when is_binary(id), do: id
  defp resource_id(id), do: to_string(id)

  # What the action was given, in the shape `changeset.attributes` has on the
  # in-memory path. Called before redaction, because it needs the real values.
  #
  # An atomic update keeps what it sets in `changeset.atomics`, in three kinds:
  #
  #   * a plain value, which counts as given;
  #   * an expression standing for an input or an update default (a type with
  #     `cast_atomic/3`, or `updated_at`). Its value is read from the returned
  #     record;
  #   * an expression a change set, such as `count + 1`. It is not input, and
  #     is recorded in `changes`.
  #
  # A value the write did not return (`%Ash.NotLoaded{}`) is left out.
  def given(%Ash.Changeset{} = changeset, record) do
    Enum.reduce(changeset.atomics, changeset.attributes, fn {name, value}, given ->
      case given_value(changeset, record, name, value) do
        {:ok, value} -> Map.put(given, name, value)
        :error -> given
      end
    end)
  end

  defp given_value(changeset, record, name, value) do
    case kind(changeset, name, value) do
      :value -> {:ok, value}
      :given -> returned(record, name)
      :asked -> :error
    end
  end

  # Which of the three kinds an atomic is. The lock's version counter counts as
  # an update default.
  defp kind(changeset, name, value) do
    cond do
      not Ash.Expr.expr?(value) -> :value
      input?(changeset, name) or update_default?(changeset, name) -> :given
      name == AshQuick.Info.versioning_attribute(changeset.resource) -> :given
      true -> :asked
    end
  end

  defp input?(%{action: action, params: params}, name) do
    name in List.wrap(action.accept) and
      (Map.has_key?(params, name) or Map.has_key?(params, to_string(name)))
  end

  defp update_default?(%{resource: resource}, name) do
    case Ash.Resource.Info.attribute(resource, name) do
      %{update_default: default} -> not is_nil(default)
      nil -> false
    end
  end

  defp returned(record, name) do
    case Map.get(record, name) do
      %Ash.NotLoaded{} -> :error
      value -> {:ok, value}
    end
  end

  # Only when the store has the column. An unknown input would fail the write.
  defp put_changes(row, subject, changes) do
    store = Declaration.store(subject.resource)

    if store && Ash.Resource.Info.attribute(store, :changes) do
      Map.put(row, :changes, changes)
    else
      row
    end
  end

  # What the write changed, keyed by attribute name, with `from` and `to` as the
  # store would hold them.
  #
  # Called before the changeset is redacted, because whether a sensitive
  # attribute changed can only be told from the real values.
  #
  # `from` comes from `changeset.data` (or `stood/2`), `to` from `written/2`.
  # Nothing here reads from the data layer: this runs inside every audited
  # write.
  def changes(%Ash.Changeset{} = changeset, record, redacted, arguments) do
    attributes = Ash.Resource.Info.attributes(changeset.resource)
    written = written(changeset, record)

    case changeset.action.type do
      :create ->
        created(written, attributes, redacted)

      :update ->
        changeset
        |> updated(written, attributes, redacted, read?(changeset.data))
        |> put_expressions(changeset, attributes, redacted, arguments)

      :destroy ->
        destroyed(stood(changeset, record), attributes, redacted)
    end
  end

  # What the write set, keyed by attribute name. A value set atomically may be
  # an expression, so its result is read from the returned record.
  defp written(changeset, record) do
    for {name, _value} <- changeset.atomics,
        into: changeset.attributes,
        do: {name, Map.get(record, name)}
  end

  # A create has no `from`. A name that is not an attribute is dropped by the
  # comprehension filter.
  defp created(written, attributes, redacted) do
    for {name, new} <- written,
        attribute = find(attributes, name),
        into: %{},
        do: {name, to_entry(attribute, new, redacted)}
  end

  # Only attributes the action set. An attribute set to the value it already
  # held leaves no entry.
  defp updated(changeset, written, attributes, redacted, read?) do
    for {name, new} <- written,
        attribute = find(attributes, name),
        entry = update_entry(attribute, Map.get(changeset.data, name), new, redacted, read?),
        into: %{},
        do: {name, entry}
  end

  defp update_entry(attribute, old, new, redacted, read?) do
    cond do
      not known?(read?, old) ->
        Map.put(to_entry(attribute, new, redacted), :from_unknown, true)

      not known?(true, new) ->
        %{from: value(attribute, old, redacted), to_unknown: true}

      # Compared on the real values, so a sensitive attribute set to the same
      # value is left out.
      dump(attribute, old) == dump(attribute, new) ->
        nil

      true ->
        %{from: value(attribute, old, redacted), to: value(attribute, new, redacted)}
    end
  end

  # Keeps the expression a change set as `expr`, next to `from` and `to`. Only
  # the third kind in `given/2`.
  #
  # Secrets are only worked out when there is an expression.
  defp put_expressions(entries, changeset, attributes, redacted, arguments) do
    asked =
      for {name, value} <- changeset.atomics,
          Map.has_key?(entries, name),
          kind(changeset, name, value) == :asked,
          do: name

    if asked == [] do
      entries
    else
      secrets = Expression.secrets(changeset, redacted, arguments)

      Enum.reduce(asked, entries, fn name, entries ->
        text = expression(changeset, find(attributes, name), attributes, redacted, secrets)
        Map.update!(entries, name, &Map.put(&1, :expr, text))
      end)
    end
  end

  defp expression(changeset, %{name: name} = attribute, attributes, redacted, secrets) do
    if name in redacted do
      @redacted
    else
      changeset
      |> Expression.expression(name)
      |> Expression.render(attribute, attributes, secrets)
    end
  end

  # A `select` can leave the new value out of the returned record.
  defp to_entry(attribute, new, redacted) do
    if known?(true, new),
      do: %{to: value(attribute, new, redacted)},
      else: %{to_unknown: true}
  end

  # The record a destroy removed. A bulk destroy run as one query loads no
  # record first, so the rows it returned are used. Only then: elsewhere the
  # returned record can be a hand-built struct full of nils.
  defp stood(%{data: %Ash.Changeset.OriginalDataNotAvailable{}}, record), do: record
  defp stood(changeset, _record), do: changeset.data

  # A destroy records every attribute of the record.
  defp destroyed(stood, attributes, redacted) do
    read? = read?(stood)

    for attribute <- attributes, into: %{} do
      old = Map.get(stood, attribute.name)

      if known?(read?, old) do
        {attribute.name, %{from: value(attribute, old, redacted)}}
      else
        {attribute.name, %{from_unknown: true}}
      end
    end
  end

  # Whether the record was really read. A hand-built struct holds defaults, so
  # its `nil`s mean nothing. AshPostgres and `Ash.DataLayer.Ets` both mark what
  # they return as `:loaded`.
  defp read?(%{__meta__: %Ecto.Schema.Metadata{state: :loaded}}), do: true
  defp read?(_data), do: false

  defp known?(false, _old), do: false
  defp known?(true, %Ash.NotLoaded{}), do: false
  defp known?(true, _old), do: true

  # Only real attributes get an entry.
  defp find(attributes, name), do: Enum.find(attributes, &(&1.name == name))

  # A redacted value is not dumped. A nested `sensitive?` field is redacted in
  # the dumped value, so an entry can read the same on both sides when only a
  # nested secret changed.
  defp value(%{name: name} = attribute, value, redacted) do
    if name in redacted,
      do: @redacted,
      else: Redaction.redact(dump(attribute, value), attribute.type, attribute.constraints)
  end

  # The value as the store would hold it. A type that cannot dump falls back to
  # `storable/1`, because failing the write over it would be worse.
  defp dump(%{type: type, constraints: constraints}, value) do
    case Ash.Type.dump_to_embedded(type, value, constraints) do
      {:ok, dumped} -> storable(dumped)
      _error -> storable(value)
    end
  rescue
    _error -> storable(value)
  end

  # An actor can be a record or already an id. No actor gives `nil`. Any other
  # actor cannot be named and fails the write, which is better than a row saying
  # nobody did it.
  defp actor_id(_subject, nil), do: nil

  defp actor_id(subject, actor) do
    case id(actor) do
      nil -> raise AshQuick.Audit.ActorError, resource: subject.resource, actor: actor
      id -> id
    end
  end

  defp id(%{id: id}), do: id
  defp id(id) when is_binary(id) or is_integer(id), do: id
  defp id(_actor), do: nil

  # Makes a value safe to store as JSON.
  #
  # A tuple becomes a list. A struct that can encode itself (a `Money`, a
  # `DateTime`) is kept, and one that cannot is flattened to its fields, so that
  # writing the entry never fails the write it describes.
  #
  # A resource's record keeps only its attributes. The rest is Ash's own
  # bookkeeping, and `__meta__` cannot be encoded at all.
  #
  # A union is stored as its value.
  defp storable(%Ash.Union{value: value}), do: storable(value)

  defp storable(%struct{} = value) do
    cond do
      Ash.Resource.Info.resource?(struct) ->
        value
        |> Map.take(Enum.to_list(Ash.Resource.Info.attribute_names(struct)))
        |> storable()

      Jason.Encoder.impl_for(value) != Jason.Encoder.Any ->
        value

      true ->
        value |> Map.from_struct() |> Map.delete(:__meta__) |> storable()
    end
  end

  defp storable(%{} = value), do: Map.new(value, fn {key, value} -> {key, storable(value)} end)

  defp storable(value) when is_list(value), do: Enum.map(value, &storable/1)

  defp storable(value) when is_tuple(value), do: value |> Tuple.to_list() |> storable()

  defp storable(value) when is_pid(value) or is_reference(value) or is_function(value),
    do: inspect(value)

  defp storable(value), do: value

  # Only the keys asked for: `action_source` and the ones in `record_context`. A
  # context can hold anything, such as file bytes. A listed key whose value is
  # not an atom or a string is dropped.
  defp context(%{resource: resource, context: %{} = context}) do
    for key <- Enum.uniq([:action_source | Declaration.record_context(resource)]),
        {:ok, value} <- [Map.fetch(context, key)],
        is_atom(value) or is_binary(value),
        into: %{},
        do: {key, value}
  end

  defp context(_subject), do: %{}
end
