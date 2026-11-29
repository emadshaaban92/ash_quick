defmodule AshQuick.Audit.Expression do
  @moduledoc false
  # Renders the text an audit entry keeps for an expression a change set, such
  # as `count + 1`.
  #
  # Text is stored, not the expression struct: nothing evaluates it again, and
  # the struct is Ash internals that change between versions.
  #
  # The expression is kept as it is right after the action's changes ran
  # (`remember/1`). Later Ash wraps it in constraint checks, which would bury
  # `count + 1` under a dozen lines. The attribute type's own cast is already
  # there at that point and is undone here for a string.
  #
  # Ash has also replaced every `^arg(...)`, `^actor(...)` and
  # `^atomic_ref(...)` with a literal by then, so secrets are replaced before
  # rendering (see `secrets/3`).

  alias Ash.Query.Function.Fragment
  alias Ash.Query.Function.If
  alias Ash.Query.Function.StringTrim
  alias Ash.Query.Function.Type
  alias Ash.Query.Operator.Eq

  alias AshQuick.Audit.Redaction

  defmodule Redacted do
    @moduledoc false
    # Stands in for a secret. Renders as the redaction marker, unquoted.
    defstruct []

    defimpl Inspect do
      def inspect(_redacted, _opts), do: "**redacted**"
    end
  end

  defmodule Grouped do
    @moduledoc false
    # An operand that is itself an operator. Ash prints without parentheses, so
    # `(count + 1) * 2` would read `count + 1 * 2`.
    defstruct [:expression]

    defimpl Inspect do
      import Inspect.Algebra

      def inspect(%{expression: expression}, opts),
        do: concat(["(", to_doc(expression, opts), ")"])
    end
  end

  @redacted "**redacted**"

  # The context key the expressions are kept under. `AshQuick.Audit.Row` never
  # copies it into the row.
  @context :ash_quick_audit_expressions

  @doc """
  Keeps the expressions `changeset.atomics` holds now, for `expression/2`.
  """
  def remember(%Ash.Changeset{} = changeset) do
    case for {name, value} <- changeset.atomics,
             Ash.Expr.expr?(value),
             into: %{},
             do: {name, value} do
      expressions when expressions == %{} -> changeset
      expressions -> Ash.Changeset.put_context(changeset, @context, expressions)
    end
  end

  @doc """
  The expression `remember/1` kept for `name`, or, for one a later change set,
  what the changeset holds now.
  """
  def expression(%Ash.Changeset{} = changeset, name) do
    case changeset.context do
      %{@context => %{^name => expression}} -> hydrate(expression, changeset.resource)
      _context -> Keyword.fetch!(changeset.atomics, name)
    end
  end

  # Resolves calls written by name (`if`, `string_trim`) into their functions,
  # as Ash does before the data layer sees them.
  defp hydrate(expression, resource) do
    case Ash.Filter.hydrate_refs(expression, %{resource: resource, public?: false}) do
      {:ok, hydrated} -> hydrated
      {:error, _error} -> expression
    end
  end

  @doc """
  The changeset without what `remember/1` kept, which can hold a secret the way
  `atomics` can.
  """
  def forget(%Ash.Changeset{} = changeset),
    do: %{changeset | context: Map.delete(changeset.context, @context)}

  @doc """
  What may not appear in a rendered expression: the values of the sensitive
  arguments the write was given (`given`), and those of the sensitive attributes
  on either side of it (`held`), which `^atomic_ref(...)` or a pinned record
  field can carry into another attribute's expression.

  `attributes` and `arguments` are the names `AshQuick.Audit.Change` redacts.
  Read off the changeset before it is redacted.
  """
  def secrets(%Ash.Changeset{} = changeset, attributes, arguments) do
    atomics = Map.new(changeset.atomics)

    given =
      for name <- arguments,
          value = Map.get(changeset.arguments, name),
          not is_nil(value),
          do: value

    held =
      for name <- attributes,
          source <- [changeset.data, changeset.attributes, atomics],
          value = Map.get(source, name),
          not is_nil(value),
          not is_struct(value, Ash.NotLoaded),
          not Ash.Expr.expr?(value),
          do: value

    %{given: given ++ nested(changeset, :given), held: held ++ nested(changeset, :held)}
  end

  # Nested `sensitive?` fields count as secrets too: in an argument as given, in
  # an attribute as held. See `AshQuick.Audit.Redaction`.
  defp nested(changeset, :given) do
    for %{name: name, type: type, constraints: constraints} <-
          Redaction.arguments(changeset.resource, changeset.action),
        value <- [Map.get(changeset.arguments, name)],
        secret <- Redaction.secrets(value, type, constraints),
        do: secret
  end

  defp nested(changeset, :held) do
    atomics = Map.new(changeset.atomics)

    for %{name: name, type: type, constraints: constraints} <-
          Ash.Resource.Info.attributes(changeset.resource),
        source <- [changeset.data, changeset.attributes, atomics],
        value = Map.get(source, name),
        not is_struct(value, Ash.NotLoaded),
        not Ash.Expr.expr?(value),
        secret <- Redaction.secrets(value, type, constraints),
        do: secret
  end

  @doc """
  The expression as one line, without the wrappers Ash added, and with
  `secrets` replaced. `attribute` is the one it sets; `attributes` all of the
  resource's.
  """
  def render(expression, attribute, attributes, secrets) do
    text =
      expression
      |> uncast(attribute)
      |> hide(attributes, secrets)
      |> group()
      |> inspect(limit: :infinity, printable_limit: :infinity)
      # Ash's `if` and `cond` force line breaks. A newline inside a string
      # literal renders as `\n`, so only layout is joined here.
      |> String.replace(~r/\n\s*/, " ")

    # The walk does not reach inside an `exists` or an aggregate's filter. If a
    # secret still shows, the whole text is redacted.
    if leaks?(text, secrets), do: @redacted, else: text
  end

  # Undoes `Ash.Type.String.cast_atomic/2`: `string_trim/1` unless `trim?:
  # false`, then nil for an empty result unless `allow_empty?: true`.
  defp uncast(expression, %{type: type, constraints: constraints}) do
    if string?(type) do
      case {Keyword.get(constraints, :allow_empty?, false), expression} do
        {false, %If{arguments: [%Eq{left: trimmed, right: ""}, nil, trimmed]}} ->
          untrim(trimmed, constraints)

        {false, expression} ->
          expression

        {true, expression} ->
          untrim(expression, constraints)
      end
    else
      expression
    end
  end

  defp untrim(%StringTrim{arguments: [expression]} = trimmed, constraints) do
    if Keyword.get(constraints, :trim?, true), do: expression, else: trimmed
  end

  defp untrim(expression, _constraints), do: expression

  defp string?(Ash.Type.String), do: true

  defp string?(type) do
    Ash.Type.NewType.new_type?(type) and Ash.Type.NewType.subtype_of(type) == Ash.Type.String
  end

  # Once a sensitive argument was given, every literal is hidden: Ash can fold
  # `1 + ^arg(:bonus)` into one value, so no literal can be trusted. Otherwise
  # only a literal equal to a held secret, or a string containing one, is
  # hidden.
  defp hide(expression, attributes, secrets) do
    Ash.Filter.map(expression, fn
      %Fragment{} = fragment ->
        {:halt, hide_fragment(fragment, attributes, secrets)}

      %Type{arguments: [value, type, constraints]} = cast ->
        if read_as_attribute?(attributes, type, constraints),
          do: {:halt, hide(value, attributes, secrets)},
          else: cast

      # The arguments of an unresolved call are a list.
      list when is_list(list) ->
        list

      node ->
        if Ash.Expr.expr?(node), do: node, else: {:halt, hide_value(node, secrets)}
    end)
  end

  # Every operand that is an operator gets parentheses. Working out which ones
  # are needed would copy Ash's grammar.
  defp group(%{__operator__?: true, left: left, right: right} = operator),
    do: %{operator | left: operand(left), right: operand(right)}

  defp group(%Ash.Query.Call{operator?: true, args: args} = call),
    do: %{call | args: Enum.map(args, &operand/1)}

  defp group(%Ash.Query.Call{args: args} = call), do: %{call | args: group(args)}

  defp group(%Fragment{} = fragment) do
    extra =
      case fragment.extra do
        %{original: [sql | values]} = extra -> %{extra | original: [sql | group(values)]}
        extra -> extra
      end

    %{fragment | arguments: group(fragment.arguments), extra: extra}
  end

  defp group(%{__function__?: true, arguments: arguments} = function),
    do: %{function | arguments: group(arguments)}

  defp group(%Ash.Query.BooleanExpression{left: left, right: right} = expression),
    do: %{expression | left: group(left), right: group(right)}

  defp group(%Ash.Query.Not{expression: expression} = negated),
    do: %{negated | expression: group(expression)}

  defp group(list) when is_list(list), do: Enum.map(list, &group/1)
  defp group({key, value}) when is_atom(key), do: {key, group(value)}
  defp group(other), do: other

  defp operand(%{__operator__?: true} = operator), do: %Grouped{expression: group(operator)}
  defp operand(%Ash.Query.Call{operator?: true} = call), do: %Grouped{expression: group(call)}
  defp operand(other), do: group(other)

  # Ash casts an `^atomic_ref(...)` to the other attribute's type with all its
  # constraints.
  defp read_as_attribute?(attributes, type, constraints),
    do: Enum.any?(attributes, &(&1.type == type and &1.constraints == constraints))

  # A fragment renders from its original arguments (`extra.original`), not the
  # parsed ones `Ash.Filter.map/2` walks. Its SQL is the developer's, never a
  # value.
  defp hide_fragment(%Fragment{} = fragment, attributes, secrets) do
    arguments =
      Enum.map(fragment.arguments, fn
        {:raw, _sql} = raw -> raw
        {tag, value} -> {tag, hide(value, attributes, secrets)}
      end)

    extra =
      case fragment.extra do
        %{original: [sql | values]} = extra ->
          %{extra | original: [sql | Enum.map(values, &hide(&1, attributes, secrets))]}

        extra ->
          extra
      end

    %{fragment | arguments: arguments, extra: extra}
  end

  # `nil` and atoms other than booleans are names, not secrets.
  defp hide_value(value, _secrets) when is_nil(value), do: value
  defp hide_value(value, _secrets) when is_atom(value) and not is_boolean(value), do: value
  defp hide_value(_value, %{given: [_ | _]}), do: %Redacted{}

  defp hide_value(value, %{held: held}) do
    if Enum.any?(held, &contains?(value, &1)), do: %Redacted{}, else: value
  end

  # A literal equal to a secret is always redacted. A secret inside a longer
  # text is only matched from this length up, because a short one turns up by
  # chance (a pin of "nt" inside `count`).
  @shortest_found_inside 4

  defp contains?(value, secret) when is_binary(value) and is_binary(secret),
    do: value == secret or (findable?(secret) and String.contains?(value, secret))

  defp contains?(value, secret), do: value == secret

  defp leaks?(text, %{given: given, held: held}) do
    Enum.any?(given ++ held, fn secret ->
      printed = printed(secret)
      findable?(printed) and String.contains?(text, printed)
    end)
  end

  defp findable?(secret),
    do: is_binary(secret) and String.length(secret) >= @shortest_found_inside

  defp printed(secret) when is_binary(secret), do: secret
  defp printed(secret) when is_number(secret), do: to_string(secret)
  defp printed(%Decimal{} = secret), do: Decimal.to_string(secret)
  defp printed(_secret), do: nil
end
