# Versioning and audit

Both are on by default for every resource with the extension, and both
change how every write behaves. Read this guide before you add the extension
to a resource.

## Versioning

Every `:update` and `:destroy` checks that the record's `version` is still
the one the caller loaded, and then adds one to it. This is an optimistic
lock. It means three things for code that calls the resource:

1. **Every caller must handle `Ash.Error.Changes.StaleRecord`.** If someone
   else changed the record after you loaded it, your write matches no row.
   You get this error, and their change is not overwritten.
2. **Each action keeps its own `require_atomic?`.** The lock works for both
   atomic and non-atomic updates. An update that can run atomically still
   does. An update with a change that cannot be atomic says
   `require_atomic? false`, as on any resource. `Ash.update_many/4` over
   loaded records locks each one in a single `MERGE` (PostgreSQL 17, see the
   [Installation guide](installation.md)).
3. **A bulk write by query, or by `:atomic_batches`, needs the `:stream`
   strategy when it changes something the lock counts.** In both cases Ash
   builds one changeset without the rows' versions, so the lock cannot use
   the atomic strategy. Pass `strategy: [:atomic, :stream]`. Each row is
   then loaded and locked one by one, with its own changeset, notification
   and audit row. This is correct but slower, so choose your batch sizes
   with that in mind.

An update that changes nothing does not check or raise the version. Changes
to the bookkeeping fields alone do not count as a change.

Two writes are not checked: an update to a record you built by hand with
version `1`, and an upsert.

Versioning is on by default because a lost concurrent write is silent, and
you cannot get it back. Turn it off where nothing can be lost, such as an
append-only log or a row that only one writer touches:

```elixir
ash_quick do
  versioning do
    enabled? false
  end
end
```

See "Versioning" in the `AshQuick` moduledoc for the details: when a write
counts as a change, hand-built records, and upserts.

## The audit store

Every audited write adds one row per record to a store. The store is an Ash
resource in your app, and the installer generates it. Set it for the whole
app as `:audit_resource`, or for one resource with `audit do store ... end`.
`AshQuick.Audit.Store` lists the attributes it must accept.

Follow three rules when you write or change a store:

- **Keep it simple.** Give it no validations, and nothing else that can
  refuse a row. The row is written in the same transaction as the audited
  write. If the store refuses the row, the write fails with
  `AshQuick.Audit.WriteError`.
- **Allow `nil` in `actor_id` and `real_actor_id`.** A write with no actor
  is recorded with both set to `nil`. On a resource that sets
  `inserted_by` and `updated_by`, this only happens for a destroy, because
  a create or an update with no actor is refused.
- **Protect its reads.** AshQuick writes to the store with
  `authorize?: false`, so the store's policies only apply to other access.
  The generated store forbids every read until you edit its `:read` policy.

The row stores the audited record's `id` as text. The generated store keeps
`resource_id` as a `:string`, so one store works for resources with UUID
keys and resources with integer keys.

To turn the audit off for a resource:

```elixir
ash_quick do
  audit do
    enabled? false
  end
end
```

Two more options: `exclude_actions` leaves single actions out of the log,
and `record_sensitive` records a `sensitive?` value that would otherwise be
stored as `"**redacted**"`. See "Audit" in the `AshQuick` moduledoc.

## What changed

A row's `attributes` and `arguments` hold the input the action was given. Its
`changes` holds the old and new value of each attribute that changed:

```elixir
%{
  "name" => %{"from" => "Northwind", "to" => "Northwind Online"},
  "price" => %{"from" => %{"amount" => "10.00", "currency" => "USD"},
               "to" => %{"amount" => "12.50", "currency" => "USD"}}
}
```

- A create records only `to`.
- A destroy records a `from` value for every attribute.
- An attribute set to the value it already had is left out.
- `from` comes from the record the caller loaded. It is never read again
  from the database.
- When the old value is not known, the entry says `from_unknown: true`. It
  never says `from: nil`.

`AshQuick.Audit.Change` documents the rest: atomic writes, expressions,
relationships, and how sensitive values are redacted.

**`changes` is optional.** A store without the attribute still gets its
rows, without the changes. To add it to an existing store, add the column:

```elixir
# in the store resource, inside `attributes`
attribute :changes, :map, allow_nil?: false, default: %{}, public?: true
```

```console
$ mix ash.codegen add_audit_log_changes
```

## Auditing reads

Reads are not recorded by default. A resource can list the read actions to
record. These should be the actions that open one record, such as a
confidential document:

```elixir
ash_quick do
  audit do
    read_actions [:open]
  end
end
```

Each record a listed read returns gets one row, with `action_type: :read`.
The rows are written before the records are returned, so a read that cannot
be recorded fails.

A QuickView details page can read its record more than once. If its
`default_action` is a listed action, each visit records a read when the
socket connects, and one more each time a change somewhere else makes the
page reload the record. An update form or a destroy confirmation reads its
record through the same action, so opening one records a read too. See
`AshQuick.Audit.Preparation`.

## Context

A row's `context` holds two things:

- `action_source`. Every QuickView sets it. A background job should set it
  too: `context: %{action_source: "nightly_sync"}`.
- The top-level context keys the resource lists in `record_context`, when
  their value is an atom or a string.

Every other key is dropped. See `AshQuick.Audit.Change`.
