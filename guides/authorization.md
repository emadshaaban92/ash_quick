# Authorization

AshQuick uses your Ash policies. A page shows what the actor may read, and
offers the actions the actor may run. AshQuick adds two things of its own:
which routes a scope may open, and a way for a policy to know which part of
a page is asking.

## Controls follow policies

A menu or a button leaves out any action the actor may not run.

If the actor opens a form by its URL and may not run the action at all, the
form shows an "Access Forbidden" panel. The panel shows the policy's
`error_message` when it has one.

When a policy refuses a run, the flash shows that policy's `error_message`.
With no message, it shows "You don't have permission to do that."

- The policy's message is a msgid, like Ash's own messages. It goes through
  `:error_translator`, so add it to your `errors` catalogue.
- Only the message is shown, never the policy breakdown.
- If `error_message` is a function that returns its own exception, that
  exception replaces the policy error, and the flash shows the fixed
  sentence above.

## Field policies

Field policies decide what a page shows:

- A column hidden on every record is left out.
- A value hidden on one record is shown as a dimmed dash.
- An update form never shows, prefills or sends a field the reader may not
  see on that record. The same goes for an argument with the same name as
  such a field. So saving the form leaves the field as it is.
- An update form whose inputs are all hidden this way shows the forbidden
  panel.
- A bulk form leaves out a field that is hidden from the actor on any of
  the records, because its value would be written to all of them.

Field policies only control reading. They do not stop a write that comes
another way: the same action can run through an API, a script or an event
sent by hand. To refuse writes to a field, add an action policy with
`changing_attributes/1`:

```elixir
policy [action_type(:update), changing_attributes([:salary])] do
  authorize_if actor_attribute_equals(:role, :admin)
end
```

For a field that everyone reads but only some actors may write, use a
`read_only_fields` entry with an `AshQuick.ReadOnlyFields.Check`. See
"Read-only fields" in the `AshQuick` moduledoc.

## Surfaces

A page calls `AshQuick.can?/4` to decide which controls to show. The call
sets `action_source` in the action's context to the surface that is asking:
`:ash_quick_details`, `:ash_quick_list` or `:ash_quick_list_bulk`.

So a policy can apply to one surface only. For example, you can hide a
button on the list where it makes no sense, without forbidding the action
for an API. For the API, a validation error is the better answer than
`Forbidden`:

```elixir
policy action(:approve) do
  forbid_if context_equals(:action_source, :ash_quick_list)
  authorize_if MyApp.Checks.ActorIsReviewer
end
```

A control only opens the action. The run itself always has the source
`AshQuick.form_source/0` (`:ash_quick_form`), whether it came from the
control, from an event sent by hand, or from a typed URL.

The form source is **not** one of the three surfaces, on purpose. A policy
written for a surface does not apply to the run. So a run that is out of
date or forged reaches the action's own validation, not a `Forbidden`. A
rule that depends on the record's state therefore needs two parts: a
surface policy that hides the button, and a validation that refuses the
write.

If a QuickView must never run an action at all, forbid the form source too:

```elixir
policy action(:impersonate) do
  forbid_if context_equals(:action_source, :ash_quick_list)
  forbid_if context_equals(:action_source, :ash_quick_form)
  authorize_if MyApp.Checks.ActorIsAdmin
end
```

Two more notes:

- For an action the resource does not define, `AshQuick.can?/4` returns
  `false`. It does not raise.
- In a custom template, call `AshQuick.can?/4`, not `Ash.can?/2`, so your
  controls follow the same policies.

### Validations run on every check

To check an action's policies, AshQuick builds the action's changeset. That
runs the action's changes and validations, on every page that makes the
check.

The bulk menu checks each update and destroy with no row selected, and the
list checks `:create`. For these, Ash builds the changeset over an empty
struct, where `changeset.data.id` is `nil`. A validation that queries by
the record's id still runs its query each time.

There are two ways to avoid that. Move the validation to the run, because
only a real run reaches a `before_action` hook:

```elixir
destroy :destroy do
  require_atomic? false
  validate MyApp.Catalog.Category.Validations.Unused, before_action?: true
end
```

Or return `:ok` for a check. `AshQuick.probe?/1` tells a check from a run:

```elixir
def validate(changeset, _opts, _context) do
  if AshQuick.probe?(changeset), do: :ok, else: check_unused(changeset.data.id)
end
```

## Routes

`AshQuick.AccessControl` says which routes a scope may open. You name it on
the nav, and the sidebar and the apps grid only show the routes it allows.

This is a separate question from `Ash.can?`. A filter policy allows the
action and returns no rows, so `can?` would say yes for a page that turns
out empty.

### The route gate

`AshQuick.LiveView.RouteGate` enforces the access control. Without it, the
sidebar hides a page, but a typed URL still opens it. Put it last in the
live session's `on_mount` (see the [Installation guide](installation.md)).

- On every navigation, including a live patch, it asks the access control
  for the routes of `@scope`.
- It refuses any other path with
  `AshQuick.LiveView.RouteGate.NotAllowedError`, which is a 403.
- A tab that is impersonating someone is sent to `"/"` with a flash
  instead. The `fallback:` option changes that path. The moduledoc explains
  why.
- With no access control configured, it refuses to mount.

`mix ash_quick.check` reports a QuickView that is routed in a live session
without the gate.

### Your own gate

If you keep your own gate, match paths the way the router reads them, or
call `AshQuick.LiveView.RouteGate.allowed?/3`. Phoenix serves `//users` as
`/users`, so a gate that matches the raw path by prefix would let a grant
for `/` open every page. See "A gate of your own" in `AshQuick.Check` for
how to tell the check about your gate.

### Links to records

A list or a details page links a record's name to the record's page when
the access control grants the reader that page. This is a route check only.
It does not ask whether the reader may read that record.
