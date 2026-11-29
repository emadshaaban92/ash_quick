defmodule AshQuick.Scope do
  @moduledoc """
  The contract for a host's scope: who really did this, and from where.

  `Ash.Scope.ToOpts` says which actor an action runs as. It does not say
  who the person behind that actor is during an impersonation, which IP the
  request came from, or the actor's timezone and locale. AshQuick needs all
  four. Audit records the first two on every row, and the impersonation
  banner and the translated UI need the rest.

      defmodule MyApp.Scope do
        use AshQuick.Scope,
          actor: :current_user,
          tenant: :current_tenant,
          real_actor: :real_user,
          ip: :ip

        defstruct [:current_user, :current_tenant, :real_user, :ip, :theme]
      end

  This generates the `Ash.Scope.ToOpts` implementation and the
  `AshQuick.Scope.ToProvenance` one. The module does not compile if a name
  given to `use` is not a field of the struct. The struct is the host's
  own, and can have other fields, such as `:theme` above.

  ## Options

  Each option names a **struct field**, not a value.

    * `:actor` — required. The actor `Ash.Scope.ToOpts.get_actor/1` returns.
    * `:tenant` — the tenant. Leave it out in a single-tenant app.
    * `:real_actor` — the person behind the actor. **Defaults to the actor
      field.** In a host with no impersonation the two are always equal.
    * `:impersonating?` — a boolean field that says an impersonation is in
      progress. Without it, the answer comes from comparing the actor with
      the real actor.
    * `:ip` — the address the request came from. Without it, the IP is
      `nil`, which is right for a scope built outside a request.
    * `:timezone` — the reader's zone. The host decides where it comes
      from: the user, the organisation, or the browser. Read it with
      `timezone/1`. When it is left out, or is not a zone
      `config :ash_quick, timezones:` allows, `AshQuick.Config.timezone/0`
      is used. A QuickView shows timestamps in this zone, and a form's
      timestamp input starts with it as the zone the time is typed in.
    * `:locale` — the actor's locale. Read it with `locale/1`. When it is
      left out, `AshQuick.Config.locale/0` is used. An export is written in
      a task of its own, and uses this locale. A page uses the locale of
      the host's Gettext backend.

  ## Why a macro and a protocol

  The protocol lets a host have more than one scope module (web, job,
  API), like `Ash.Scope.ToOpts`. But a protocol alone checks nothing: a
  missing `defimpl` would first show as a `Protocol.UndefinedError` inside
  audit, in production. So the macro generates the implementations and
  checks the fields at compile time.

  `contract_violations/1` lists what a scope module is missing. A host can
  assert in a test that it is empty for each of its scope modules.

  ## The action context

  Code that needs the real actor often has a changeset, not a scope. So the
  generated `get_context/1` puts an `AshQuick.Scope.Provenance` struct into
  the action's **shared** context, under AshQuick's own key. Ash passes
  shared context down to nested and related actions. `provenance/1` reads
  it back from a changeset, a query or a hook's context.

  The generated `get_context/1` sets only `shared.#{inspect(:ash_quick)}`.
  A `context: %{shared: %{...}}` given to a call is deep-merged beside it
  as usual.
  """

  alias AshQuick.Scope.Provenance
  alias AshQuick.Scope.ToProvenance

  @context_key Provenance.context_key()

  @required_options [:actor]
  @optional_options [:tenant, :real_actor, :impersonating?, :ip, :timezone, :locale]
  @options @required_options ++ @optional_options

  defmacro __using__(opts) do
    fields = __validate_options__(opts, __CALLER__.module)

    quote do
      @ash_quick_scope_fields unquote(Macro.escape(fields))
      @before_compile AshQuick.Scope
    end
  end

  @doc false
  defmacro __before_compile__(env) do
    fields = Module.get_attribute(env.module, :ash_quick_scope_fields)
    __validate_fields__(env, fields)

    quote do
      defimpl Ash.Scope.ToOpts, for: unquote(env.module) do
        unquote(getter(:get_actor, fields[:actor]))
        unquote(getter(:get_tenant, fields[:tenant]))

        def get_context(scope) do
          {:ok, %{shared: %{unquote(@context_key) => AshQuick.Scope.provenance(scope)}}}
        end

        # A scope must not be able to set a tracer or turn authorization off.
        def get_tracer(_scope), do: :error
        def get_authorize?(_scope), do: :error
      end

      defimpl AshQuick.Scope.ToProvenance, for: unquote(env.module) do
        unquote(getter(:get_real_actor, fields[:real_actor]))
        unquote(getter(:get_impersonating?, fields[:impersonating?]))
        unquote(getter(:get_ip, fields[:ip]))
        unquote(getter(:get_timezone, fields[:timezone]))
        unquote(getter(:get_locale, fields[:locale]))
      end
    end
  end

  defp getter(name, nil) do
    quote do
      def unquote(name)(_scope), do: :error
    end
  end

  defp getter(name, field) do
    quote do
      def unquote(name)(%{unquote(field) => value}), do: {:ok, value}
    end
  end

  @doc false
  def __validate_options__(opts, module) when is_list(opts) do
    Enum.each(opts, fn
      {key, field} when key in @options and is_atom(field) and not is_nil(field) ->
        :ok

      {key, _field} when key in @options ->
        raise ArgumentError,
              "#{inspect(module)}: `use AshQuick.Scope` expects #{inspect(key)} to name a " <>
                "struct field as an atom"

      {key, _field} ->
        raise ArgumentError,
              "#{inspect(module)}: unknown `use AshQuick.Scope` option #{inspect(key)}. " <>
                "Known options: #{inspect(@options)}"

      other ->
        raise ArgumentError,
              "#{inspect(module)}: `use AshQuick.Scope` expects a keyword list, got " <>
                inspect(other)
    end)

    Enum.each(@required_options, fn key ->
      Keyword.has_key?(opts, key) ||
        raise ArgumentError,
              "#{inspect(module)}: `use AshQuick.Scope` requires #{inspect(key)}, naming the " <>
                "struct field that holds it"
    end)

    Keyword.put_new(opts, :real_actor, opts[:actor])
  end

  def __validate_options__(_opts, module) do
    raise ArgumentError,
          "#{inspect(module)}: `use AshQuick.Scope` expects a literal keyword list of options"
  end

  @doc false
  def __validate_fields__(env, fields) do
    declared = struct_fields!(env)

    for {option, field} <- fields, field not in declared do
      raise ArgumentError,
            "#{inspect(env.module)}: `use AshQuick.Scope` names #{inspect(field)} as its " <>
              "#{inspect(option)}, but the struct has no such field. Struct fields: " <>
              "#{inspect(declared)}"
    end

    :ok
  end

  defp struct_fields!(env) do
    Enum.map(Macro.struct_info!(env.module, env), & &1.field)
  rescue
    _ ->
      reraise ArgumentError,
              [
                message:
                  "#{inspect(env.module)}: `use AshQuick.Scope` requires the module to define " <>
                    "a struct, so that the fields it names can be read off one"
              ],
              __STACKTRACE__
  end

  @doc """
  The `AshQuick.Scope.Provenance` for a scope, a changeset, a query, an action
  input, or a hook's context.

  For a scope, it is read through `AshQuick.Scope.ToProvenance`. For
  anything that carries an action's context, it is read from the shared
  context, where the generated `get_context/1` put it.

  It never returns `nil`, and does not raise for a subject without the
  contract. A scope that implements only `Ash.Scope.ToOpts` gives its actor
  as its real actor, which is right for a host without impersonation.
  `contract_violations/1` reports what such a scope is missing.
  """
  def provenance(subject) do
    case ToProvenance.impl_for(subject) do
      nil -> %Provenance{real_actor: actor(subject)}
      _impl -> build(subject)
    end
  end

  defp build(subject) do
    actor = actor(subject)
    real_actor = get(ToProvenance.get_real_actor(subject), actor)

    %Provenance{
      real_actor: real_actor,
      impersonating?:
        get(ToProvenance.get_impersonating?(subject), impersonating?(actor, real_actor)),
      ip: get(ToProvenance.get_ip(subject), nil),
      timezone: get(ToProvenance.get_timezone(subject), nil),
      locale: get(ToProvenance.get_locale(subject), nil)
    }
  end

  defp get({:ok, value}, _default), do: value
  defp get(:error, default), do: default

  # Compared by id, because two loads of the same user can differ in loaded
  # fields.
  defp impersonating?(actor, real_actor), do: identity(real_actor) != identity(actor)

  defp identity(%{id: id}), do: id
  defp identity(other), do: other

  @doc """
  The actor of a scope, a changeset, a query, an action input, or a hook's
  context. `nil` when there is none.
  """
  # Ash implements `ToOpts` for scopes and hook contexts but not for these three
  # structs.
  def actor(%Ash.Changeset{context: context}), do: get_in(context, [:private, :actor])
  def actor(%Ash.Query{context: context}), do: get_in(context, [:private, :actor])
  def actor(%Ash.ActionInput{context: context}), do: get_in(context, [:private, :actor])

  def actor(subject) do
    case Ash.Scope.ToOpts.impl_for(subject) do
      nil -> nil
      _impl -> get(Ash.Scope.ToOpts.get_actor(subject), nil)
    end
  end

  @doc """
  The tenant of a scope, a changeset, a query, an action input, or a hook's
  context. `nil` when there is none.
  """
  def tenant(%Ash.Changeset{tenant: tenant}), do: tenant
  def tenant(%Ash.Query{tenant: tenant}), do: tenant
  def tenant(%Ash.ActionInput{tenant: tenant}), do: tenant

  def tenant(subject) do
    case Ash.Scope.ToOpts.impl_for(subject) do
      nil -> nil
      _impl -> get(Ash.Scope.ToOpts.get_tenant(subject), nil)
    end
  end

  @doc """
  The person behind the actor. It is the actor, unless an impersonation is
  in progress.
  """
  def real_actor(subject), do: provenance(subject).real_actor

  @doc """
  Whether the actor and the real actor differ.
  """
  def impersonating?(subject), do: provenance(subject).impersonating?

  @doc """
  The IP the request came from, or `nil` outside a request.
  """
  def ip(subject), do: provenance(subject).ip

  @doc """
  The reader's timezone. It is the scope's zone when
  `AshQuick.Timezones.allowed?/1` accepts it, and
  `AshQuick.Config.timezone/0` otherwise. So the configured zone is used
  when the scope names no zone, names one the time zone database cannot
  load, or names one the configuration does not allow.
  """
  def timezone(subject) do
    zone = provenance(subject).timezone
    if AshQuick.Timezones.allowed?(zone), do: zone, else: AshQuick.Config.timezone()
  end

  @doc """
  The actor's locale, or `AshQuick.Config.locale/0` when the scope has none.
  """
  def locale(subject), do: provenance(subject).locale || AshQuick.Config.locale()

  @doc """
  What `module` is missing from the contract, as a list of sentences. The
  list is empty when nothing is missing.

  A scope that implements only `Ash.Scope.ToOpts` still works (see
  `provenance/1`). But its real actor is always the actor, and its IP is
  always `nil`. This function reports that. AshQuick never calls it: assert
  in a test that it is empty for each scope module.
  """
  def contract_violations(module) when is_atom(module) do
    cond do
      not Code.ensure_loaded?(module) ->
        ["#{inspect(module)} is not a loadable module."]

      not function_exported?(module, :__struct__, 0) ->
        ["#{inspect(module)} defines no struct, so no scope can be built from it."]

      true ->
        violations(struct(module))
    end
  end

  defp violations(scope) do
    Enum.reject(
      [
        unless(Ash.Scope.ToOpts.impl_for(scope),
          do: "#{name(scope)} does not implement Ash.Scope.ToOpts, so no action can run under it."
        ),
        unless(ToProvenance.impl_for(scope),
          do:
            "#{name(scope)} does not implement AshQuick.Scope.ToProvenance, so its real actor " <>
              "and IP are unknown. Add `use AshQuick.Scope` to it."
        ),
        unless(provenance_in_context?(scope),
          do:
            "#{name(scope)} does not carry its provenance into action context under " <>
              "#{inspect(@context_key)}, so audit cannot record who really acted. Let " <>
              "`use AshQuick.Scope` generate `get_context/1`."
        )
      ],
      &is_nil/1
    )
  end

  defp provenance_in_context?(scope) do
    match?(
      {:ok, %{shared: %{@context_key => %Provenance{}}}},
      Ash.Scope.ToOpts.get_context(scope)
    )
  rescue
    _ -> false
  end

  defp name(scope), do: inspect(scope.__struct__)
end
