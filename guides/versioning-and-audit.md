# Versioning and audit

Both are on for every resource carrying the extension unless it turns them
off, and both change how every write behaves. Read this before adopting.

## Versioning

Every `:update` and `:destroy` is filtered on the `version` the actor loaded
and bumps it. Three consequences for code that calls the resource:

1. **`Ash.Error.Changes.StaleRecord` is a live failure mode every caller
   handles.** A write against a record someone else has since changed matches
   no row and comes back as that error rather than overwriting them.
2. **Each action keeps its own `require_atomic?`.** The lock works on both of
   Ash's paths, so an update that can run atomically does, and one with a
   change that cannot says `require_atomic? false` as it would on any
   resource. `Ash.update_many/4` over loaded records locks each one in a
   single `MERGE` (PostgreSQL 17, see the
   [Installation guide](installation.md)).
3. **A bulk write by query, or by `:atomic_batches`, takes `:stream` instead
   when it changes anything the lock counts.** Ash hands both one changeset
   without the rows' versions, so the lock declines the atomic strategy. Pass
   `strategy: [:atomic, :stream]` and each row is locked in memory: a real
   changeset, notification and audit row per record. Correct, and not free:
   size the batches accordingly.

An update that ends up a genuine no-op neither bumps nor filters, and changes
to the bookkeeping fields do not count as changes for this purpose. Two
writes are not checked: a hand-built record carrying version `1`, and an
upsert.

It is on rather than off because losing a concurrent write is silent and
unrecoverable. Turn it off where there is nothing to lose, such as an
append-only log or a row only one writer ever touches:

```elixir
ash_quick do
  versioning do
    enabled? false
  end
end
```

"Versioning" in the `AshQuick` moduledoc has the details: when a write counts
as a change on each path, hand-built records and upserts.

## The audit store

Every audited write lands one row per record in a store: an Ash resource in
the host app, which the installer generates. Name it app-wide as
`:audit_resource`, or per resource under `audit do store ... end`.
`AshQuick.Audit.Store` lists the attributes it must accept. Three rules matter
when you write or change one:

- **Keep it dumb**: no validations, nothing that can refuse a row. It is
  written inside the transaction of every audited write, and a row it refuses
  fails the write with `AshQuick.Audit.WriteError`.
- **Let `actor_id` and `real_actor_id` be `nil`.** A write with no actor is
  recorded with both `nil`. On a resource that stamps `inserted_by` /
  `updated_by`, only a destroy gets that far, since the stamp refuses a create
  or an update with no actor.
- **Protect its reads.** AshQuick writes it with `authorize?: false`, so its
  policies govern only other access. The generated store forbids every read
  until its `:read` policy says who may read the trail.

The row records the audited record by `record.id`, written as text, and the
generated store keeps `resource_id` as a `:string`, so one store takes entries
for resources keyed by UUIDs and by integers alike.

A resource that should keep no record says so:

```elixir
ash_quick do
  audit do
    enabled? false
  end
end
```

`exclude_actions` keeps single actions out of the log, and `record_sensitive`
records a `sensitive?` value that would otherwise read `"**redacted**"`. See
"Audit" in the `AshQuick` moduledoc.

## What changed, not only what was submitted

A row's `attributes` and `arguments` say what the action was *given*;
`changes` says what the values *were*, keyed by attribute name:

```elixir
%{
  "name" => %{"from" => "Northwind", "to" => "Northwind Online"},
  "price" => %{"from" => %{"amount" => "10.00", "currency" => "USD"},
               "to" => %{"amount" => "12.50", "currency" => "USD"}}
}
```

A create records `to` alone, a destroy a `from` snapshot of every attribute,
and an attribute set to the value it already held is left out. `from` is the
record the actor loaded, never a fresh read; an unknown previous value is
`from_unknown: true`, never `from: nil`. `AshQuick.Audit.Change` documents the
rest: atomic writes, expressions kept as `expr`, relationships, and how
sensitive values are redacted at any depth.

**`changes` is optional.** A store without the attribute keeps writing rows
without it. An existing host opts in by adding the column:

```elixir
# in the store resource, beside `attributes`
attribute :changes, :map, allow_nil?: false, default: %{}, public?: true
```

```console
$ mix ash.codegen add_audit_log_changes
```

## Auditing reads

Reads are not recorded unless a resource lists the read actions to record,
the ones that open a record, such as a confidential document:

```elixir
ash_quick do
  audit do
    read_actions [:open]
  end
end
```

Every record a listed read returns gets one row, with `action_type: :read`.
A read that cannot be recorded fails, since the rows are written before the
records are handed back. A QuickView details page reads its record more than
once: with a listed action as its `default_action`, each visit records a read
when the page first renders, another when it connects, and one more every time
a change elsewhere makes it read the record again. See
`AshQuick.Audit.Preparation`.

## Context

A row's `context` holds `action_source`, which every QuickView stamps and a
background job should set (`context: %{action_source: "nightly_sync"}`), and
the top-level context keys the resource lists in `record_context`, when their
value is an atom or a string. Every other key is dropped. See
`AshQuick.Audit.Change`.
