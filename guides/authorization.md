# Authorization

AshQuick asks Ash: a page shows what the actor's policies let them read, and
offers what they let them run. Two things are its own: which routes a scope may
open, and which surface a probe comes from.

## Controls follow policies

A button the actor may not press is not drawn: menus and buttons leave out an
action the actor may not run. A form the actor may not run at all, reached by
its URL, opens on an "Access Forbidden" panel, which says the refusing
policy's `error_message` when it has one.

A run a policy refuses flashes that policy's `error_message` when it has one,
and "You don't have permission to do that." when it has none. The policy's
message is a msgid like Ash's own, so it goes through `:error_translator` too:
add it to your `errors` catalogue. Only the message is shown, never the policy
breakdown. An `error_message` function that returns an exception of its own
replaces the policy error, so the flash shows the fixed sentence instead.

## Field policies

Field policies decide what a page shows: a column hidden on every record is
left out, and a value hidden on one record reads as a muted dash. An update
form never draws, prefills or sends a field its reader may not see on the
record it updates, nor an argument named like one, so a save from the form
leaves that field as it is. An update whose every input is hidden that way
opens on the forbidden panel. A bulk form leaves out a field hidden from the
actor on any record, since its value would go to all of them.

Field policies govern reading. They don't stop a write sent another way: the
same action can run through an API, a script or a hand-sent event. To refuse
writes to a field, add an action policy with `changing_attributes/1`:

```elixir
policy [action_type(:update), changing_attributes([:salary])] do
  authorize_if actor_attribute_equals(:role, :admin)
end
```

A field only some actors may write, while everyone reads it, is a
`read_only_fields` entry with an `AshQuick.ReadOnlyFields.Check` (see
"Read-only fields" in the `AshQuick` moduledoc).

## Surfaces

`AshQuick.can?/4` is the probe a page derives its controls from, and it
stamps `action_source` in the action's context, naming the surface doing the
asking: `:ash_quick_details`, `:ash_quick_list` or `:ash_quick_list_bulk`. A
policy can therefore be scoped to a single surface, hiding a control where it
is meaningless without that same policy firing for an API, where the
precondition should surface as a validation rather than a `Forbidden`:

```elixir
policy action(:approve) do
  forbid_if context_equals(:action_source, :ash_quick_list)
  authorize_if MyApp.Checks.ActorIsReviewer
end
```

A control only opens the action. The run is stamped `AshQuick.form_source/0`
(`:ash_quick_form`) however it was reached: by the control, a hand-pushed
event or a typed URL. That source is deliberately **not** a surface: a policy
scoped to the three above never fires at the run, so a stale or forged run
routes to the action's own validation (a 409 or 422) instead of a
`Forbidden`. A state gate therefore needs both a surface policy, which hides
the button, and a validation, which refuses the write. Where QuickView must
never run an action at all, forbid the form source too:

```elixir
policy action(:impersonate) do
  forbid_if context_equals(:action_source, :ash_quick_list)
  forbid_if context_equals(:action_source, :ash_quick_form)
  authorize_if MyApp.Checks.ActorIsAdmin
end
```

An action the resource does not define answers `false` rather than raising.
Custom templates should call `AshQuick.can?/4` rather than a bare
`Ash.can?/2`, so their controls follow the same policies.

### Validations run on every probe

A probe builds the action's changeset to check its policies, and building it
runs the action's changes and validations, on every page that probes. The bulk
menu probes each update and destroy it derives with no row selected, and the
list probes `:create`, so Ash builds those changesets over an empty struct,
where `changeset.data.id` is `nil`. A validation that queries by the record's
id still runs its query for every probe. Defer it to the run, which is the
only caller that reaches a `before_action` hook:

```elixir
destroy :destroy do
  require_atomic? false
  validate MyApp.Catalog.Category.Validations.Unused, before_action?: true
end
```

or answer `:ok` for a probe, which `AshQuick.probe?/1` tells apart from a run:

```elixir
def validate(changeset, _opts, _context) do
  if AshQuick.probe?(changeset), do: :ok, else: check_unused(changeset.data.id)
end
```

## Routes

`AshQuick.AccessControl` answers which routes a scope may open. It is named on
the nav, which every rendering of the sidebar and the apps grid filters
through. It is not `Ash.can?`: a filter policy allows the action and returns
no rows, so `can?` says yes for a page that would be empty.

`AshQuick.LiveView.RouteGate`, last in the live session's `on_mount` (see the
[Installation guide](installation.md)), is what makes it binding. On every
navigation, a live patch included, it asks the access control for the routes
`@scope` holds and refuses any other path with
`AshQuick.LiveView.RouteGate.NotAllowedError`, a 403. Without it the sidebar
hides a page and a typed URL still opens it. A tab standing in for somebody is
sent to `"/"` with a flash instead (`fallback:` moves it), since its first
render ran as the real actor; the module says why. With no access control to
ask it refuses to mount. `mix ash_quick.check` reports a QuickView routed in a
live session without it.

A host that keeps a gate of its own should match paths the way the router
reads them, or call `AshQuick.LiveView.RouteGate.allowed?/3`: Phoenix serves
`//users` as `/users`, so a gate that matches the raw path by prefix lets a
`/` grant open every page. "A gate of your own" in `AshQuick.Check` says how
to name such a gate to the check.

A details page and a list link the records they name for a reader the access
control grants the record's page. That is a route grant: it does not ask
whether the reader may read that record.
