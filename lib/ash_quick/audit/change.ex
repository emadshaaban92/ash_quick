defmodule AshQuick.Audit.Change do
  @moduledoc """
  The change that writes audit entries. It passes each batch of writes to
  the resource's `AshQuick.Audit.Store`.

  Auditing is on unless a resource turns it off. So this change is added to
  every create, update and destroy of a resource with the AshQuick
  extension. Two kinds of resource never get it: the audit store itself,
  and an embedded resource, whose writes are recorded as part of its
  parent's. A resource that turns auditing off, and wants only some of its
  actions audited, adds the change to those actions by hand.

  ## What is recorded

  Every audited write is recorded, including one with no actor, such as a
  background job, a scheduled task or an integration. Its row has
  `actor_id: nil`.

  A resource whose bookkeeping stamps the actor (`inserted_by` and
  `updated_by`, which are on once `:actor_resource` is configured, unless
  declared `false`) refuses a create or an update with no actor. So on such
  a resource, the rows with `actor_id: nil` are destroys. A create or an
  update that nobody is behind needs an actor to stamp there, or a resource
  that stamps none.

  To record what made a write, put a name under `action_source` in the
  action's context, as in `context: %{action_source: "nightly_sync"}`. It
  is kept in the row's `context`. Nothing requires it. It is useful on any
  write a person did not make through a form, because one key across the
  app gives one filter across the log.

  Nothing else in the context is kept unless the resource asks for it. A
  row keeps `action_source` and the top-level keys listed in
  `record_context`, and drops every other key:

      audit do
        record_context [:import_batch]
      end

  A listed key is kept only when its value is an atom or a string. A map, a
  list or a struct under it is dropped. `sensitive?` does not apply to
  context, so keep a value out of the log by not listing its key.

  There are two ways to keep a write out of the log: name its action in
  `exclude_actions`, or turn auditing off for the resource. Passing no
  actor is not one of them.

  An action named in `exclude_actions` records nothing. Use it for an
  action that authorizes and sends notifications but writes nothing, where
  a row for each record would report a change that did not happen.

  A write that changes nothing is still recorded. For example, an
  `:impersonate` action on a user resource can accept no input and return
  its record unchanged. The entry that names who ran it is the reason to
  audit it.

  ## What changed

  `attributes` and `arguments` record what the action was given. `changes`
  records the values before and after. It is a map keyed by attribute name.
  For a create or an update, each entry holds `from` and `to`. For a
  destroy, it holds `from` for the whole record. An attribute set to the
  value it already had is left out, because an edit form posts every field.

  The column is optional. A store without a `changes` attribute records
  rows without it. To turn it on, add the attribute to the store and run
  `mix ash.codegen`:

      attribute :changes, :map, allow_nil?: false, default: %{}, public?: true

  `from` is read from the record the actor loaded (`changeset.data`), never
  from a new read. The entry is written in the transaction of the write,
  and a read there would run on every audited write. So:

    * On an unversioned resource, `from` is what the actor last saw.
      Another write may have replaced it since.
    * On a versioned resource, the optimistic lock rules that out, except
      for the attributes named in `versioning_ignored_attributes`.

  A previous value that is not known is written as `from_unknown: true`,
  never as `from: nil`, because `nil` is a value a column can hold. This
  happens in three cases:

    * an attribute the read did not `select`
    * a record that was never read, such as a hand-built `%Brand{id: id}`
    * a bulk update run as one query, which never reads its rows

  A bulk destroy run as one query does not read its rows either. But the
  data layer returns the rows it deleted, and `from` is read from those.

  Only attributes appear in `changes`. A `has_many` or `many_to_many`
  change is a write to the other resource. It is recorded in that
  resource's own entries, and shows here in `arguments` as the input the
  action was given. An embedded resource is an attribute. It is recorded
  whole on both sides, with its sensitive fields redacted (see "Secrets"
  below).

  Values are dumped the way the store holds them. So a `Money` or a list of
  embedded resources reads back as JSON, not as an inspected struct. In
  `attributes` and `arguments`, an embedded value or any resource's record
  is also reduced to its attributes, without Ash's own metadata fields.

  ## Atomic writes

  An update or destroy that keeps Ash's default `require_atomic? true` runs
  atomically, and its entry is still written. An atomic update holds what
  it sets in `changeset.atomics`, not in `changeset.attributes`, as a value
  or as an expression only the data layer evaluates. So `to` is read from
  the record the write returned. This is true on every path, so an
  `atomic_update` on a non-atomic action is recorded too. A new value the
  returned record does not hold, because a `select` left it out, is written
  as `to_unknown: true`.

  The entry's `attributes` are the same on both paths. An accepted input,
  and an update default such as `updated_at`, are kept as values (and
  redacted), even where Ash turned them into an expression. An
  `atomic_update` that a change asked for, such as `count + 1`, is not
  input on either path.

  On an unversioned resource, `from` is still what the actor loaded. So two
  `count + 1` writes at the same time can leave an entry with
  `from: 0, to: 2`. On a versioned resource, the optimistic lock refuses a
  write against a stale copy on this path too, so `from` is what the row
  held.

  An attribute that a change set with an expression keeps the expression in
  `changes`, as text, beside the value it came to:

      count: %{from: 0, to: 2, expr: "count + 1"}

  About this text:

    * It is how Ash prints the expression (its `Inspect` implementations),
      on one line and never cut short. It can change between Ash versions.
    * Ash prints the operands of an operator without parentheses. So each
      operand that is itself an operator gets them: `(count + 1) * 2` is
      not stored as `count + 1 * 2`.
    * Values read as Elixir writes them: `Decimal.new("1.50")`,
      `~U[2026-11-03 10:00:00Z]`.
    * By the time it is written, Ash has put the action's arguments, the
      actor and any `^atomic_ref(...)` into the expression as values. So
      `count + ^arg(:by)` reads `count + 5`. See "Secrets" below for values
      that must not show.
    * It is kept as the action's changes wrote it: before Ash wraps it in a
      required check and a check for each constraint, and without the trim
      and empty check of `Ash.Type.String`.
    * Only an expression a change asked for is kept. An accepted input, an
      update default or a versioned resource's counter that Ash or the lock
      turned into an expression has no `expr`.

  ## Secrets

  A `sensitive?` attribute or argument is replaced with `"**redacted**"` in
  the changeset's attributes, arguments and params before the batch is
  passed to the store. The changeset is redacted, not the row, so anything
  else that gets the batch gets the redacted one too. Without this, the
  first resource with a password argument would write the plain password
  into a table that is never rotated, and that everyone with audit access
  can read.

  This covers a value the write does not store, such as a password that is
  hashed before it reaches the column, or a token exchanged for something
  else. Those three fields hold the only copy of such a value.

  A value the write does store is different. `changeset.data` and the
  result record are passed as they are. They are typed structs, and
  `"**redacted**"` is not a `Money` or a `:utc_datetime`. The value is in
  the resource's own column anyway. So a store column that copies whole
  records chooses to keep a second copy of it.

  `changes` is redacted the same way, on both sides. A sensitive attribute
  not named in `record_sensitive` reads
  `%{from: "**redacted**", to: "**redacted**"}`, and its `expr` is
  `"**redacted**"` too. Whether it changed is worked out from the real
  values, before the changeset is redacted. So a secret set to the value it
  already had leaves no entry, and one that did change gets one.

  ### Secrets in expressions

  An expression on any other attribute can still hold a secret, where the
  change pinned a sensitive argument or read a sensitive attribute:

    * Once the action is given a sensitive argument, every value in its
      expressions reads `**redacted**`, as in `count + **redacted**`. This
      is because Ash folds a part made only of values, such as
      `1 + ^arg(:bonus)`, into one number, and no comparison with the
      secret would find it.
    * Otherwise, a value equal to the value of a sensitive attribute, before
      or after the write, is redacted. So is a string that contains one at
      least four characters long.
    * If a secret of that length still shows in the text after that, in a
      place the redaction does not reach, such as inside an `exists`, the
      whole expression is redacted.
    * A shorter secret is only matched whole, because inside other text it
      would match by chance.

  A redacted `expr` hides how the value was built, not the value.
  `name <> "/" <> ^atomic_ref(:pin)` records
  `expr: ~s[name <> ("/" <> **redacted**)]` and a `to` that holds the pin,
  because `name` is not sensitive, and redaction goes by attribute.

  ### Nested secrets

  A `sensitive?` field nested in a value is redacted the same way, at any
  depth. This covers a field of an embedded resource, of each item of a
  list of them, of a union's member, or of a map, struct, keyword list or
  tuple whose `fields` constraint types it.

  It is redacted in `attributes`, `arguments`, `params` and `atomics`. In
  `changes` it reads `"**redacted**"` inside the dumped value, so the rest
  of the embed still reads as the store holds it. Whether the attribute
  changed is worked out from the real values first. So an embed whose only
  change is a nested secret still gets its entry, with the same `from` and
  `to`.

  For expressions, a nested secret counts like a whole one. One inside an
  argument redacts every value in the expressions, and one inside an
  attribute is matched like that attribute's value.

  A union is read by its `storage`. Where the member cannot be known, as
  with raw input in `params`, the value is checked as every member it could
  be, so a field that is sensitive in any of them is redacted. A union in
  `attributes` and `arguments` is stored as its value, which is what its
  own JSON encoder writes. So an embed inside one is reduced to its
  attributes like any other.

  An argument that a `manage_relationship` change reads is redacted by the
  type it declares, like any other. Then it is redacted as input to the
  related resource: that resource's `sensitive?` attributes, and the
  `sensitive?` arguments of any of its actions, are redacted in each item.
  So `arguments.lines` keeps each line but not its secret. This goes one
  level deep: the related resource's own managed arguments are not
  followed.

  ### Recording a sensitive value

  To record a value even though it is `sensitive?`, name it in
  `record_sensitive`, which is set for each resource:

      audit do
        record_sensitive [:masked_card_number]
      end

  It names the resource's own attributes and arguments. A nested field is
  always redacted, because an embedded resource has no AshQuick extension
  to list its own.
  """

  use Ash.Resource.Change

  require Ash.Tracer

  alias AshQuick.Audit.Declaration
  alias AshQuick.Audit.Expression
  alias AshQuick.Audit.Redaction
  alias AshQuick.Audit.Row
  alias AshQuick.Audit.Store

  # The marker Ash itself uses for a hidden value (`Ash.Helpers.redact/1`).
  @redacted "**redacted**"

  # Nothing is added to the write. The entry is built in `after_batch/3`, which
  # Ash also runs on the atomic path, so an audited action needs no
  # `require_atomic? false`.
  #
  # The expressions the action's changes set are remembered here, because by
  # `after_batch/3` Ash has wrapped them in constraint checks. See
  # `AshQuick.Audit.Expression`.
  @impl true
  def batch_change(changesets, _opts, _context) do
    Enum.map(changesets, &Expression.remember/1)
  end

  @impl true
  def atomic(changeset, _opts, _context), do: {:ok, Expression.remember(changeset)}

  @impl true
  def after_batch([{changeset, _record} | _] = changesets_and_results, _opts, context) do
    if excluded?(changeset) do
      :ok
    else
      Ash.Tracer.span :custom, "Audit Log", changeset.context[:private][:tracer] do
        log(changesets_and_results, context.actor)
      end
    end
  end

  # A bulk update whose changesets all failed arrives empty.
  def after_batch([], _opts, _context), do: :ok

  defp excluded?(%Ash.Changeset{resource: resource, action: %{name: name}}) do
    name in Declaration.exclude_actions(resource)
  end

  # A batch is one action on one resource, so the names to redact are worked out
  # once.
  defp log([{changeset, _record} | _] = changes, actor) do
    {attributes, arguments} = to_redact(changeset)

    fields = %{
      attributes: Ash.Resource.Info.attributes(changeset.resource),
      arguments: Redaction.arguments(changeset.resource, changeset.action)
    }

    changes
    |> Enum.map(&entry(&1, attributes, arguments, fields))
    |> Store.write(actor)
  end

  # `changes` and the given values are worked out before redacting, because both
  # need the real values. See `AshQuick.Audit.Row.given/2`.
  defp entry({changeset, record}, attributes, arguments, fields) do
    given = Row.given(changeset, record)

    {redact_changeset(%{changeset | attributes: given}, attributes, arguments, fields), record,
     Row.changes(changeset, record, attributes, arguments)}
  end

  # An atomic update holds its input in `atomics`, so secrets are redacted there
  # and in the expressions kept in the context too.
  #
  # Each value is redacted by name first, then field by field for nested
  # `sensitive?` fields. See `AshQuick.Audit.Redaction`.
  defp redact_changeset(%Ash.Changeset{} = changeset, attributes, arguments, %{
         attributes: fields,
         arguments: action_arguments
       }) do
    %{
      Expression.forget(changeset)
      | attributes: redact(changeset.attributes, attributes, fields),
        atomics: redact_atomics(changeset.atomics, attributes, fields),
        arguments: redact(changeset.arguments, arguments, action_arguments),
        params:
          changeset.params
          |> redact(param_keys(attributes ++ arguments))
          |> redact_nested(fields ++ action_arguments, &[&1, to_string(&1)])
    }
  end

  # Expressions are left to `AshQuick.Audit.Expression`, which redacts what it
  # renders.
  defp redact_atomics(atomics, names, fields) do
    for {name, value} <- Enum.reduce(names, atomics, &Keyword.replace(&2, &1, @redacted)),
        do: {name, redact_atomic(value, Enum.find(fields, &(&1.name == name)))}
  end

  defp redact_atomic(@redacted, _field), do: @redacted
  defp redact_atomic(value, nil), do: value

  defp redact_atomic(value, %{type: type, constraints: constraints}) do
    if Ash.Expr.expr?(value), do: value, else: Redaction.redact(value, type, constraints)
  end

  # Params are raw input, so a name can arrive as an atom or a string key.
  defp param_keys(names), do: Enum.flat_map(names, &[&1, to_string(&1)])

  @doc false
  # The attribute and argument names whose values are never stored. Used for a
  # write's changeset and for an audited read's query.
  def to_redact(%{resource: resource, action: action}) do
    recorded = Declaration.record_sensitive(resource)

    {sensitive_names(Ash.Resource.Info.attributes(resource)) -- recorded,
     sensitive_names(action.arguments) -- recorded}
  end

  defp sensitive_names(fields) do
    for %{sensitive?: true, name: name} <- fields, do: name
  end

  @doc false
  # Redacts `names` whole, then every nested `sensitive?` field in the values of
  # `fields`.
  def redact(values, names, fields) do
    values
    |> redact(names)
    |> redact_nested(fields, &[&1])
  end

  # `Map.replace/3` skips a name the changeset never set.
  defp redact(values, names), do: Enum.reduce(names, values, &Map.replace(&2, &1, @redacted))

  defp redact_nested(values, fields, keys) do
    for %{name: name, type: type, constraints: constraints} <- fields,
        key <- keys.(name),
        reduce: values do
      values ->
        case Map.fetch(values, key) do
          {:ok, value} when value != @redacted ->
            Map.put(values, key, Redaction.redact(value, type, constraints))

          _other ->
            values
        end
    end
  end
end
