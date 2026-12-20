defmodule AshQuick.LiveView.CustomFilter do
  @moduledoc false
  @enforce_keys [:uuid, :operator]
  defstruct [:uuid, :operator, :field_name, :value, :children, :path]

  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.FilterField
  alias AshQuick.LiveView.LocalDatetime
  alias AshQuick.LiveView.MapFilter
  alias AshQuick.LiveView.Utils

  require Ash.Expr
  import Ash.Expr, only: [expr: 1, ref: 1]

  # Operators that take no value.
  @valueless ~w(is_nil is_not_nil)

  # Every operator `FilterForm` offers. Only these are read from a link: Ash's
  # filter input would read any other name as an operator, a field or a
  # relationship to filter through.
  @operators ~w(equals not_equals gt gte lt lte contains not_contains starts_with ends_with
                in not_in has_any on) ++ @valueless

  # Operators that ask whether a map has a key. They take no value either.
  @key_operators MapFilter.key_operators()

  # The operators that join a group's rows.
  @group_operators ~w(and or)

  # The operators of every record row, and of one through belongs_to hops only.
  @record_operators ~w(in not_in) ++ @valueless
  @one_record_operators ~w(equals not_equals)

  # The operators of a `Money` row.
  @money_operators ~w(equals not_equals gt gte lt lte)

  # Written as a bare name: AshQuick does not depend on `ash_money`.
  @money_type AshMoney.Types.Money

  @string_types [Ash.Type.String, Ash.Type.CiString]

  @to_many [:has_many, :many_to_many]

  @offered_types [
    Ash.Type.UUID,
    Ash.Type.UUIDv7,
    Ash.Type.Atom,
    Ash.Type.Boolean,
    Ash.Type.String,
    Ash.Type.CiString,
    Ash.Type.Date,
    Ash.Type.Integer,
    Ash.Type.Decimal,
    Ash.Type.DateTime,
    Ash.Type.UtcDatetimeUsec,
    Ash.Type.UtcDatetime,
    Ash.Type.Float
  ]

  @doc """
  Adds a row, or a group holding one row, under the group `uuid` names.

  `leaf` is the row's starting `field_name` and `operator`: the form's first
  offered field, since no field is one every resource offers.
  """
  def add_filter(filter, uuid, nested, leaf)

  def add_filter(%__MODULE__{uuid: uuid, children: children} = filter, uuid, "true", leaf)
      when is_list(children) do
    new_uuid = Ash.UUID.generate()

    %__MODULE__{
      filter
      | children:
          children ++
            [
              %__MODULE__{
                uuid: new_uuid,
                operator: "and",
                children: []
              }
            ]
    }
    |> add_filter(new_uuid, "false", leaf)
  end

  def add_filter(%__MODULE__{uuid: uuid, children: children} = filter, uuid, "false", leaf)
      when is_list(children) do
    %__MODULE__{filter | children: children ++ [new_leaf(leaf)]}
  end

  def add_filter(%__MODULE__{children: children} = filter, uuid, nested, leaf)
      when is_list(children) do
    %__MODULE__{filter | children: Enum.map(children, &add_filter(&1, uuid, nested, leaf))}
  end

  def add_filter(%__MODULE__{} = filter, _uuid, _nested, _leaf) do
    filter
  end

  @doc """
  `filter` narrowed by `row` too: what it filtered by, and `row` beside it.

  An And root takes `row` as one more of its rows, unless it holds the same
  row already. Any other root, an Or among them, becomes a group of its own
  under a new And root beside `row`: added under an Or, the row would widen
  the list rather than narrow it. With no filter, or one that filters by
  nothing, `row` is the whole filter.
  """
  def and_also(filter, %__MODULE__{} = row) do
    case filter do
      %__MODULE__{} = filter ->
        if applied?(filter), do: narrow(filter, row), else: only(row)

      nil ->
        only(row)
    end
  end

  @doc """
  One filter keeping only what every one of `filters` keeps, or `nil` when
  none holds a row. The rows of an And root join the new root's own, and
  any other root, an Or among them, goes under it as a group, as
  `and_also/2` nests one. A row with no value yet is kept, so the joined
  filter still says it holds one.
  """
  def all_of(filters) do
    filters
    |> Enum.reject(&is_nil/1)
    |> Enum.flat_map(fn
      %__MODULE__{operator: "and", children: children} when is_list(children) -> children
      %__MODULE__{} = root -> [root]
    end)
    |> case do
      [] -> nil
      children -> %__MODULE__{uuid: Ash.UUID.generate(), operator: "and", children: children}
    end
  end

  @doc """
  Whether `filter` holds a row that filters by nothing, anywhere in its
  tree: one with no value yet, which `applied?/1` is false for and
  `build_ash_filter/2` skips. A group whose rows were all removed holds
  none.
  """
  def unapplied_rows?(%__MODULE__{} = filter),
    do: filter |> leaves() |> Enum.any?(&(not group?(&1) and not applied?(&1)))

  defp narrow(%__MODULE__{operator: "and", children: [_ | _] = children} = root, row) do
    if Enum.any?(children, &same_row?(&1, row)),
      do: root,
      else: %__MODULE__{root | children: children ++ [row]}
  end

  defp narrow(%__MODULE__{} = root, row),
    do: %__MODULE__{uuid: Ash.UUID.generate(), operator: "and", children: [root, row]}

  defp only(row), do: %__MODULE__{uuid: Ash.UUID.generate(), operator: "and", children: [row]}

  defp same_row?(%__MODULE__{} = node, row) do
    not group?(node) and
      Map.take(node, [:field_name, :operator, :value, :path]) ==
        Map.take(row, [:field_name, :operator, :value, :path])
  end

  @doc """
  A row comparing `leaf`'s field by its operator, with no value yet: one on
  a map, whose `leaf` holds a `:path`, starts with no key.
  """
  def new_leaf(%{field_name: field_name, operator: operator} = leaf) do
    %__MODULE__{
      uuid: Ash.UUID.generate(),
      field_name: field_name,
      operator: operator,
      value: "",
      path: Map.get(leaf, :path)
    }
  end

  @doc "The node `uuid` names anywhere in `filter`'s tree, or `nil`."
  def find(%__MODULE__{uuid: uuid} = filter, uuid), do: filter

  def find(%__MODULE__{children: children}, uuid) when is_list(children),
    do: Enum.find_value(children, &find(&1, uuid))

  def find(%__MODULE__{}, _uuid), do: nil

  def update_filter(%__MODULE__{uuid: uuid} = filter, uuid, key, value) do
    Map.put(filter, key, value)
  end

  def update_filter(%__MODULE__{children: children} = filter, uuid, key, value)
      when is_list(children) do
    %__MODULE__{filter | children: Enum.map(children, &update_filter(&1, uuid, key, value))}
  end

  def update_filter(%__MODULE__{} = filter, _uuid, _key, _value) do
    filter
  end

  def remove_filter(%__MODULE__{children: children} = filter, uuid) when is_list(children) do
    %__MODULE__{
      filter
      | children:
          children |> Enum.reject(&(&1.uuid == uuid)) |> Enum.map(&remove_filter(&1, uuid))
    }
  end

  def remove_filter(%__MODULE__{} = filter, _uuid) do
    filter
  end

  @doc """
  `filter` without the rows that name one of `field_names`, anywhere in its
  tree, or `nil` when `filter` is itself such a row.
  """
  def reject_fields(filter, field_names), do: reject_rows(filter, &(&1.field_name in field_names))

  @doc """
  `filter` without the rows `reject?` answers true for, anywhere in its tree,
  or `nil` when `filter` is itself such a row, or is `nil`.
  """
  def reject_rows(nil, _reject?), do: nil

  def reject_rows(%__MODULE__{children: [_ | _] = children} = filter, reject?) do
    children =
      children
      |> Enum.map(&reject_rows(&1, reject?))
      |> Enum.reject(&is_nil/1)

    %__MODULE__{filter | children: children}
  end

  def reject_rows(%__MODULE__{} = filter, reject?),
    do: if(reject?.(filter), do: nil, else: filter)

  @doc """
  `filter` without the node `uuid` names, or `nil` when what is left filters by
  nothing: the list then reads as it would with no filter, and so does its URL.
  """
  def without(%__MODULE__{uuid: uuid}, uuid), do: nil

  def without(%__MODULE__{} = filter, uuid) do
    filter = remove_filter(filter, uuid)
    if applied?(filter), do: filter
  end

  @doc """
  `filter` with only the rows that filter by something, `applied?/1`, and
  the groups holding one, or `nil` when none does: what Apply writes into
  the URL, so a row left without a value adds nothing to the link.
  """
  def applied_only(%__MODULE__{} = filter), do: if(applied?(filter), do: prune(filter))

  defp prune(%__MODULE__{children: [_ | _] = children} = group),
    do: %__MODULE__{group | children: children |> Enum.filter(&applied?/1) |> Enum.map(&prune/1)}

  defp prune(%__MODULE__{} = row), do: row

  @doc """
  Whether `filter` filters by anything: a row with a field and a value, or
  with an operator that takes none, as Is Empty, or a group holding one. A row
  left without a value is skipped by `build_ash_filter/2`, and so is a group
  of only such rows.
  """
  def applied?(%__MODULE__{children: [_ | _] = children}), do: Enum.any?(children, &applied?/1)

  def applied?(%__MODULE__{field_name: field_name, operator: operator, value: value}),
    do:
      is_binary(field_name) and is_binary(operator) and
        (value_shape(operator) == :none or has_value?(value))

  defp has_value?(value) when is_list(value), do: Enum.any?(value, &has_value?/1)
  defp has_value?(value), do: value not in [nil, ""]

  @doc """
  What a row's value is, by its operator: `:none` for Is Empty and Is Not
  Empty, and a map row's Key Exists and Key Missing, which compare with
  nothing; `:list` for Any Of, None Of and Has Any Of;
  `:day` for On Day, a date naming a whole day of a timestamp; and `:scalar`
  for the rest.
  """
  def value_shape(operator) when operator in @valueless, do: :none
  def value_shape(operator) when operator in @key_operators, do: :none
  def value_shape(operator) when operator in ~w(in not_in has_any), do: :list
  def value_shape("on"), do: :day
  def value_shape(_operator), do: :scalar

  @doc """
  The value a row keeps when its operator changes from `from` to `to`: as it
  was when both take the same kind of value, one value in or out of a list,
  and nothing otherwise, since a date is no instant and neither is anything
  Is Empty compares with.
  """
  def reshape_value(value, from, to) do
    case {value_shape(from), value_shape(to)} do
      {same, same} -> value
      {:scalar, :list} -> if has_value?(value), do: [value], else: []
      {:list, :scalar} -> value |> List.wrap() |> Enum.find("", &has_value?/1)
      {_, :list} -> []
      _ -> ""
    end
  end

  @doc """
  The nodes the list shows as one chip each: the root's own rows and groups
  that filter by something, or the root itself when a link made it a row.
  """
  def chips(%__MODULE__{children: children}) when is_list(children),
    do: Enum.filter(children, &applied?/1)

  def chips(%__MODULE__{} = filter), do: if(applied?(filter), do: [filter], else: [])

  @doc "The rows of `filter`'s tree that filter by something, in order."
  def applied_leaves(%__MODULE__{} = filter),
    do: filter |> leaves() |> Enum.filter(&applied?/1)

  @doc """
  The fields of `resource` the filter form offers, before field policies narrow
  them, as `FilterField`s: public, `filterable?` attributes, aggregates and
  calculations of a type it has a row for, but no belongs_to relationship's
  source attribute, no `sensitive?` field, no field filterable by simple
  equality only, and no calculation without an expression.

  With `names`, a list's `filterable:`, those it names, in its order: each a
  field of `resource`, or `{relationship, field}`, a field reached through a
  public belongs_to relationship that has a read to read its destination
  with, one the filter offers on that destination, or `:defaults`, which
  stands for the fields offered unsaid, in their order, always: a field
  named `defaults` is offered only through it. A field is offered
  once, where it is first named. Any other name is left out, so a caller
  that refuses one checks it with `filterable_field?/2`. Unsaid, only
  `resource`'s own fields are offered.

  A name can also be a record row's, which picks related records rather
  than comparing a field of them: `relationship`, a public belongs_to,
  has_many or many_to_many, or `{relationship, belongs_to}`, a public
  belongs_to of that relationship's destination. Each relationship has a
  read to read its destination with, and the last destination is an
  AshQuick resource with one primary key and a lookup action, which the
  row searches its records through.
  """
  def filterable_fields(resource, names \\ nil)

  def filterable_fields(resource, nil),
    do: resource |> own_fields() |> Enum.map(&FilterField.own(resource, &1))

  def filterable_fields(resource, names) do
    own = own_fields(resource)
    by_name = Map.new(own, &{&1.name, &1})

    names = names |> Enum.flat_map(&expand_defaults(&1, own)) |> Enum.uniq()

    for name <- names, field = filterable_field(resource, name, by_name), do: field
  end

  # `:defaults` stands for the default fields, in their order. A field named
  # before the marker keeps its place.
  defp expand_defaults(:defaults, own), do: Enum.map(own, & &1.name)
  defp expand_defaults(name, _own), do: [name]

  defp filterable_field(resource, name, by_name) when is_atom(name) do
    case by_name[name] do
      nil -> record_field(resource, [name])
      field -> FilterField.own(resource, field)
    end
  end

  defp filterable_field(resource, {relationship, name}, _by_name)
       when is_atom(relationship) and is_atom(name) do
    with %{} = through <- filterable_relationship(resource, relationship),
         %{} = field <- through.destination |> own_fields() |> Enum.find(&(&1.name == name)) do
      FilterField.through(through, field)
    else
      _ -> record_field(resource, [relationship, name])
    end
  end

  defp filterable_field(_resource, _name, _by_name), do: nil

  # A record row asks, inside an `exists`, whether any related record is one of
  # the picked ones. The first hop may be to-many, the second must be a
  # belongs_to, and there is no third.
  defp record_field(resource, [name]) do
    with %{} = relationship <- record_relationship(resource, name, @to_many ++ [:belongs_to]),
         %{} = key <- record_key(relationship.destination) do
      FilterField.records([relationship], key)
    end
  end

  defp record_field(resource, [first, second]) do
    with %{} = first <- record_relationship(resource, first, @to_many ++ [:belongs_to]),
         %{} = second <- record_relationship(first.destination, second, [:belongs_to]),
         %{} = key <- record_key(second.destination) do
      FilterField.records([first, second], key)
    end
  end

  defp record_relationship(resource, name, types) do
    case Ash.Resource.Info.public_relationship(resource, name) do
      %{type: type} = relationship ->
        if type in types and Map.get(relationship, :filterable?, true) and
             destination_read(relationship),
           do: relationship

      nil ->
        nil
    end
  end

  # Picked records are held in the URL by one key value each. Naming them needs
  # AshQuick's display label and a lookup action.
  defp record_key(destination) do
    with [key] <- Ash.Resource.Info.primary_key(destination),
         true <- AshQuick in Spark.extensions(destination),
         :ok <- AshQuick.Lookup.Contract.check(destination) do
      Ash.Resource.Info.attribute(destination, key)
    else
      _ -> nil
    end
  end

  # Only one hop, through a belongs_to. The relationship needs a read action.
  defp filterable_relationship(resource, name) do
    case Ash.Resource.Info.public_relationship(resource, name) do
      %Ash.Resource.Relationships.BelongsTo{} = relationship ->
        if Map.get(relationship, :filterable?, true) and destination_read(relationship),
          do: relationship

      _ ->
        nil
    end
  end

  @doc "Whether `name`, as `filterable:` names it, is a record row on `resource`."
  def record_spec?(resource, name) do
    match?([%FilterField{record?: true}], filterable_fields(resource, [name]))
  end

  defp own_fields(resource) do
    belongs_to_source_attributes =
      resource
      |> Ash.Resource.Info.relationships()
      |> Enum.filter(&(&1.type == :belongs_to))
      |> Enum.map(& &1.source_attribute)

    resource
    |> Ash.Resource.Info.fields([:attributes, :aggregates, :calculations])
    # A filter on a `sensitive?` field would leak its value one character at a
    # time.
    |> Enum.reject(
      &(&1.name in belongs_to_source_attributes or AshQuick.Info.sensitive?(resource, &1.name))
    )
    |> Enum.map(&built_on/1)
    |> Enum.filter(&(&1.public? and filterable?(&1) and offered_type?(resource, &1)))
  end

  # A field typed with an `Ash.Type.NewType`, such as `AshQuick.AshTypes.Text`,
  # is treated as the type it is built on. A `Money` and a list are kept as they
  # are.
  defp built_on(%{type: type} = field) do
    type = Ash.Type.get_type(type)

    if is_atom(type) and Ash.Type.NewType.new_type?(type) and not money?(field),
      do: %{field | type: Ash.Type.get_type(Ash.Type.NewType.subtype_of(type))},
      else: field
  end

  # A `filterable? :simple_equality` field is left out: the form can put a row
  # in an Any group or under a `not`, which Ash would refuse.
  #
  # A calculation without an `expression/2` is left out too: it cannot be
  # filtered in SQL.
  defp filterable?(%{filterable?: filterable?}) when filterable? != true, do: false

  defp filterable?(%Ash.Resource.Calculation{calculation: {module, _opts}}),
    do:
      match?({:module, _}, Code.ensure_compiled(module)) and
        function_exported?(module, :expression, 2)

  defp filterable?(%Ash.Resource.Calculation{}), do: false
  defp filterable?(_field), do: true

  @doc """
  The fields of `resource` the filter form offers the visitor `scope` names,
  in its order: `filterable_fields/2`, less any field a field policy hides
  from them on every record of `action`'s read. Ash would read such a field
  as `nil` in the filter, so the list would come back empty and look like an
  answer. A field hidden on some records only stays. A field reached through
  a relationship is asked of its destination's read.

  Without `action`, the fields are not narrowed.
  """
  def offered_fields(resource, names, nil, _scope), do: filterable_fields(resource, names)

  def offered_fields(resource, names, action, scope),
    do: resource |> filterable_fields(names) |> visible(action, scope)

  @doc """
  Those of `fields`, `FilterField`s, the visitor `scope` names may see: on
  every record, or with `filter_is: false` in `opts`, on every record they
  read. A field of the list's resource is asked of `action`, the list's read;
  one reached through a relationship of the read the relationship reads its
  destination with: its `read_action`, or the destination's primary read,
  which `filterable_fields/2` offers none without. With `action` given as
  `nil`, the list's own fields are not narrowed.

  A related field is asked as the filter reads it, through the relationship:
  with `accessing_from` naming it in the context, so a policy written with
  `accessing_from/2` holds as it does for the column. Every field of a
  destination the visitor may not read through the relationship at all is
  left out, since a row on one could never match; a read policy that only
  filters the destination leaves its fields offered.

  A record row is asked of every hop, as the `exists` it is built as reads
  them, and of its destination's lookup action, read directly, as its picker
  and its chip read the records: a destination the visitor may not read so
  offers no row, since none could be picked. Its field is the destination's
  primary key, which a field policy hiding it on every record leaves out.
  """
  def visible(fields, action, scope, opts \\ []) do
    {records, fields_of} = Enum.split_with(fields, & &1.record?)

    visible =
      for {relationship, group} <- Enum.group_by(fields_of, & &1.relationship),
          {resource, read} = read_by(relationship, group, action),
          opts = through(relationship, opts),
          readable?(relationship, resource, read, scope, opts),
          by_name = Map.new(group, &{&1.field.name, &1}),
          name <- visible_names(Map.keys(by_name), resource, read, scope, opts),
          into: MapSet.new(),
          do: by_name[name].name

    visible =
      for field <- records,
          records_visible?(field, scope, opts),
          into: visible,
          do: field.name

    Enum.filter(fields, &MapSet.member?(visible, &1.name))
  end

  defp records_visible?(%FilterField{hops: hops, resource: resource, field: key}, scope, opts) do
    last = List.last(hops)
    lookup = Ash.Resource.Info.action(resource, AshQuick.Info.lookup_action(resource))

    Enum.all?(
      hops,
      &readable?(&1, &1.destination, destination_read(&1), scope, through(&1, opts))
    ) and
      readable?(last, resource, lookup, scope, context: %{}) and
      visible_names([key.name], resource, destination_read(last), scope, through(last, opts)) ==
        [key.name]
  end

  defp visible_names(names, _resource, nil, _scope, _opts), do: names

  defp visible_names(names, resource, read, scope, opts),
    do: Utils.visible_fields(names, resource, read, scope, opts)

  # The context for a related field's policies: it names the relationship the
  # field was reached through.
  defp through(nil, opts), do: opts

  defp through(relationship, opts) do
    accessing_from = %{accessing_from: %{source: relationship.source, name: relationship.name}}
    Keyword.update(opts, :context, accessing_from, &Map.merge(&1, accessing_from))
  end

  # Only a definite refusal hides a destination. A read policy that filters
  # counts as allowed in `Ash.can/3`.
  defp readable?(nil, _resource, _read, _scope, _opts), do: true
  defp readable?(_relationship, _resource, nil, _scope, _opts), do: true

  defp readable?(_relationship, resource, read, scope, opts) do
    case Ash.can({resource, read.name}, scope,
           context: opts[:context],
           alter_source?: true,
           run_queries?: false
         ) do
      {:ok, false} -> false
      {:ok, false, _error} -> false
      {:ok, true, %{filter: %Ash.Filter{expression: false}}} -> false
      _readable_or_error -> true
    end
  end

  defp read_by(nil, [field | _], action), do: {field.resource, action}

  defp read_by(relationship, _fields, _action),
    do: {relationship.destination, destination_read(relationship)}

  defp destination_read(%{read_action: nil, destination: destination}),
    do: Ash.Resource.Info.primary_action(destination, :read)

  defp destination_read(%{read_action: name, destination: destination}),
    do: Ash.Resource.Info.action(destination, name, :read)

  @doc """
  Whether the filter form offers `name`, as `filterable:` names it, on
  `resource`.
  """
  def filterable_field?(resource, name), do: filterable_fields(resource, [name]) != []

  # A field with a fixed set of values is offered whatever its type, and so is a
  # list of them. An atom without `one_of` is offered too. So is a map on
  # Postgres (`MapFilter`).
  defp offered_type?(resource, field),
    do:
      EnumOptions.kind(field) in [:single, :array] or field.type in @offered_types or
        money?(field) or MapFilter.offered?(resource, field)

  @doc """
  Whether `field`, a `FilterField`, is a map a row names a key path inside,
  as `MapFilter` reads it.
  """
  def map_field?(%FilterField{resource: resource, field: field}),
    do: MapFilter.offered?(resource, field)

  def map_field?(_field), do: false

  @doc """
  Whether `field` holds a `Money`, as AshMoney's type stores it by default: as
  a currency and an amount the data layer can read apart, the composite
  `money_with_currency` on AshPostgres. Each row compares the two, as
  `build_ash_filter/2` writes it. One stored as a map, `storage_type: :map`,
  is not offered: its amount is no number the data layer can compare.
  """
  def money?(%{type: type} = field) do
    constraints = Map.get(field, :constraints) || []

    base_type(type) == @money_type and Ash.Type.composite?(type, constraints)
  end

  def money?(_field), do: false

  defp base_type({:array, _type}), do: nil

  defp base_type(type) do
    type = Ash.Type.get_type(type)

    if Ash.Type.NewType.new_type?(type),
      do: base_type(Ash.Type.NewType.subtype_of(type)),
      else: type
  end

  @doc """
  The fields a row can name on `resource`, as `FilterField`s, by the name a
  row holds them under: every attribute, aggregate and calculation of its
  own, and those of `names`, a list's offered fields as `filterable:` names
  them, reached through a relationship, and its record rows.
  """
  def fields_by_name(resource, names \\ nil) do
    own =
      resource
      |> Ash.Resource.Info.fields([:attributes, :aggregates, :calculations])
      |> Enum.map(&FilterField.own(resource, &1))

    paths =
      resource
      |> filterable_fields(names |> List.wrap() |> Enum.reject(&(&1 == :defaults)))
      |> Enum.filter(& &1.relationship)

    Map.new(own ++ paths, &{&1.name, &1})
  end

  @doc """
  `value` cast by `field`'s type, as Ash casts a filter's values: with
  `Ash.Type.coerce/3`, which differs from `cast_input/3` for some types, an
  atom among them, which `cast_input/3` accepts only when the VM already
  knows it.

  A link can pair any field with any value, and some types raise on one they
  were never meant to see, as a list type handed a string reaches
  `Enumerable`. Only such errors read as the value being invalid; anything
  else a type raises is a bug and is left to surface.
  """
  def cast_value(field, value) do
    Ash.Type.coerce(field.type, value, Map.get(field, :constraints) || [])
  rescue
    _ in [ArgumentError, FunctionClauseError, Protocol.UndefinedError] -> {:error, "is invalid"}
  end

  @doc """
  A row's value cast as its operator reads it: nothing for Is Empty, each
  value of Any Of and None Of by `field`'s type, each of Has Any Of by the
  type of an item of `field`'s list, a date for On Day, and the value by
  `field`'s type otherwise. The first value of a list that will not cast is
  the error.

  On Day's date is read as `build_ash_filter/2` reads it, by
  `LocalDatetime.day_range/3`: an ISO 8601 date, and a day in `timezone`,
  which a zone the time zone database cannot load has none of. The row says
  so, rather than the read refusing the whole filter.
  """
  def cast_row_value(field, operator, value, timezone \\ AshQuick.Config.timezone())

  # A map row's value is kept as typed, because the map can hold any type.
  def cast_row_value(%{type: type} = field, operator, value, timezone) do
    if MapFilter.map_type?(type),
      do: {:ok, if(value_shape(operator) != :none, do: value)},
      else: cast_typed(field, operator, value, timezone)
  end

  defp cast_typed(field, operator, value, timezone) do
    case value_shape(operator) do
      :none ->
        {:ok, nil}

      :day ->
        case LocalDatetime.day_range(value, timezone) do
          {:ok, _from, _to} -> Date.from_iso8601(value)
          :error -> {:error, "is invalid"}
        end

      :list ->
        item = if operator == "has_any", do: item_field(field), else: field
        value |> List.wrap() |> Enum.filter(&has_value?/1) |> cast_values(item, [])

      :scalar ->
        cast_value(field, value)
    end
  end

  # One item of a list field. Any other field is its own item.
  defp item_field(%{type: {:array, type}} = field),
    do: %{type: type, constraints: (Map.get(field, :constraints) || [])[:items] || []}

  defp item_field(field), do: field

  defp cast_values([], _field, cast), do: {:ok, Enum.reverse(cast)}

  defp cast_values([value | rest], field, cast) do
    case cast_value(field, value) do
      {:ok, value} -> cast_values(rest, field, [value | cast])
      error -> error
    end
  end

  @doc """
  `filter` with each row comparing a `Money`, among `fields`, holding its
  value with its currency, `USD 10` for `10`: a bare amount is in the field's
  default currency, or with none, the one ex_money reads from Localize's
  locale, which a host may set per reader, USD for one and EGP for another.
  Held with its currency, the row reads the same for everyone its link
  reaches, and its chip says which. A value that will not cast is left as
  typed.
  """
  def with_currencies(filter, fields) do
    money =
      for %FilterField{name: name, field: field} <- fields,
          money?(field),
          into: %{},
          do: {name, field}

    filter
    |> applied_leaves()
    |> Enum.reduce(filter, fn %__MODULE__{
                                uuid: uuid,
                                field_name: name,
                                operator: operator,
                                value: value
                              },
                              filter ->
      with %{} = field <- money[name],
           true <- operator in @money_operators,
           {:ok, %{currency: currency, amount: amount}} <- cast_value(field, value) do
        update_filter(filter, uuid, :value, "#{currency} #{Decimal.to_string(amount, :normal)}")
      else
        _ -> filter
      end
    end)
  end

  @doc """
  The filter Ash reads `filter` as, or `nil` when it filters by nothing.

  Only what `FilterForm` could have written is read: a group joining its
  rows by `"and"` or `"or"`, and a row comparing a field by an operator the
  form offers with one value or a list of them. A link can carry any JSON,
  and Ash's filter input reads a name where an operator goes as an
  operator, a field or a relationship to filter through, so anything else
  filters by nothing.

  Options:

    * `:timezone` — the zone On Day reads its date in, as the instants from
      that day's first moment up to the next day's: the zone the list shows
      timestamps in, `AshQuick.Scope.timezone/1`, which the list passes;
      `AshQuick.Config.timezone/0` when none is given.
    * `:fields` — the fields a row can name, by name, as `fields_by_name/2`
      gives them, and the only ones: a row naming any other filters by
      nothing. Unsaid, a row can name any field. Is Empty on a string also
      keeps one holding `""`, and on a list one holding `[]`, which read as
      empty in the list, and only a field's type says which it is. A record
      row is read only with its field among them, since only its
      `FilterField` says it names records.
  """
  def build_ash_filter(filter, opts \\ []) do
    timezone = Keyword.get_lazy(opts, :timezone, &AshQuick.Config.timezone/0)
    build(filter, timezone, Keyword.get(opts, :fields, :any))
  end

  defp build(%__MODULE__{operator: operator, children: children}, timezone, fields)
       when is_list(children) and children != [] and operator in @group_operators do
    case Enum.map(children, &build(&1, timezone, fields)) |> Enum.reject(&is_nil/1) do
      [] -> nil
      filters -> %{operator => filters}
    end
  end

  defp build(%__MODULE__{children: [_ | _]}, _timezone, _fields), do: nil

  # Only a known operator on an offered field is read.
  defp build(%__MODULE__{} = row, timezone, fields) do
    cond do
      not readable_row?(row, fields) -> nil
      fields == :any -> build_row(row, timezone, %{})
      fields[row.field_name].record? -> build_records(row, fields[row.field_name])
      true -> build_row(row, timezone, fields)
    end
  end

  # A record row matches when the relationship has any picked record, by primary
  # key, inside an `exists`. So the destination's read policies apply. Is Not
  # Empty means any record, Is Empty means none. None Of is a `not` around the
  # `exists`, so a record with no related record at all is kept. Equals and Not
  # Equal are Any Of and None Of with one record.
  defp build_records(%__MODULE__{operator: "equals"} = row, %FilterField{} = field),
    do: build_records(%__MODULE__{row | operator: "in"}, field)

  defp build_records(%__MODULE__{operator: "not_equals"} = row, %FilterField{} = field),
    do: build_records(%__MODULE__{row | operator: "not_in"}, field)

  defp build_records(%__MODULE__{operator: "in", value: value}, %FilterField{} = field) do
    case value |> List.wrap() |> Enum.filter(&has_value?/1) do
      [] -> nil
      ids -> Ash.Query.Exists.new(field.path, %{to_string(field.field.name) => %{"in" => ids}})
    end
  end

  defp build_records(%__MODULE__{operator: "not_in"} = row, %FilterField{} = field) do
    if any = build_records(%__MODULE__{row | operator: "in"}, field), do: %{"not" => any}
  end

  defp build_records(%__MODULE__{operator: "is_not_nil"}, %FilterField{} = field),
    do: Ash.Query.Exists.new(field.path, %{to_string(field.field.name) => %{"is_nil" => false}})

  defp build_records(%__MODULE__{operator: "is_nil"} = row, field),
    do: %{"not" => build_records(%__MODULE__{row | operator: "is_not_nil"}, field)}

  defp readable_row?(%__MODULE__{field_name: name} = row, fields),
    do:
      is_binary(name) and readable?(row) and
        (fields == :any or (Map.has_key?(fields, name) and fits?(row, fields[name])))

  @doc """
  Whether `row` names a key path exactly when `field`, the `FilterField` it
  names, is a map: a row on a map always holds one, `[]` for any key, and a
  row on any other field none. A link can pair either with the other. A
  record row holds none, and compares by Any Of, None Of, Is Empty or Is Not
  Empty only, and through belongs_to hops only by Equals or Not Equal too.
  """
  def fits?(%__MODULE__{path: path, operator: operator}, %FilterField{record?: true} = field),
    do: is_nil(path) and operator in record_operators(field)

  def fits?(%__MODULE__{path: path}, field), do: is_list(path) == map_field?(field)

  @doc """
  The operators a record row on `field` can compare by. Equals and Not Equal
  pick one record, so they are offered only where every hop is a belongs_to:
  through a to-many hop, "Tags = Red" would read as if Red were the only tag.
  """
  def record_operators(%FilterField{record?: true, hops: hops}) do
    if Enum.all?(hops, &(&1.type == :belongs_to)),
      do: @one_record_operators ++ @record_operators,
      else: @record_operators
  end

  @doc """
  Whether `row` compares by an operator `FilterForm` offers, with a value
  that operator can take: none, one value, or for Any Of, None Of and Has Any
  Of a list of them. A row on a map holds a key path, and is read by
  `MapFilter.readable?/1`. `build_ash_filter/2` reads no other row.
  """
  def readable?(%__MODULE__{path: path} = row) when not is_nil(path), do: MapFilter.readable?(row)

  def readable?(%__MODULE__{operator: operator, value: value}) when operator in @operators do
    case value_shape(operator) do
      :none -> true
      :list -> value?(value)
      _shape -> not is_list(value) and value?(value)
    end
  end

  def readable?(%__MODULE__{}), do: false

  @doc false
  # For the test that compares them with what `FilterForm` offers.
  def operators, do: @operators ++ @key_operators
  def offered_types, do: @offered_types

  # One JSON value, a list of them, or none. A link's list can also hold blanks
  # and empty lists.
  defp value?(values) when is_list(values), do: Enum.all?(values, &(&1 == [] or one_value?(&1)))
  defp value?(value), do: one_value?(value)

  defp one_value?(value), do: is_nil(value) or scalar?(value)

  defp scalar?(value), do: is_binary(value) or is_number(value) or is_boolean(value)

  # A map row is built by `MapFilter`.
  defp build_row(
         %__MODULE__{field_name: field_name, path: path, operator: operator, value: value},
         _timezone,
         _fields
       )
       when is_binary(field_name) and is_list(path) do
    case String.split(field_name, ".", parts: 2) do
      [name] ->
        MapFilter.build(FilterField.known_atom(name), path, operator, value)

      [relationship, name] ->
        if rows = MapFilter.build(FilterField.known_atom(name), path, operator, value),
          do: Ash.Query.Exists.new([FilterField.known_atom(relationship)], rows)
    end
  end

  # Is Empty on a related field means no related record has a value.
  defp build_row(%__MODULE__{field_name: field_name, operator: operator}, _timezone, fields)
       when is_binary(field_name) and operator in @valueless do
    empty = fields[field_name] && empty_value(fields[field_name].field.type)

    case {FilterField.path?(field_name), operator} do
      {true, "is_nil"} -> %{"not" => on(field_name, &filled(&1, empty))}
      {false, "is_nil"} -> on(field_name, &blank(&1, empty))
      {_path?, "is_not_nil"} -> on(field_name, &filled(&1, empty))
    end
  end

  # A link can give Any Of one value, not a list.
  defp build_row(
         %__MODULE__{field_name: field_name, operator: "in", value: value},
         _timezone,
         _fields
       )
       when is_binary(field_name) do
    case value |> List.wrap() |> Enum.filter(&has_value?/1) do
      [] -> nil
      values -> at(field_name, %{"in" => values})
    end
  end

  # As `!=`, None Of leaves out a row whose field is empty.
  defp build_row(
         %__MODULE__{field_name: field_name, operator: "not_in", value: value},
         _timezone,
         _fields
       )
       when is_binary(field_name) do
    case value |> List.wrap() |> Enum.filter(&has_value?/1) do
      [] -> nil
      values -> on(field_name, &%{"not" => %{&1 => %{"in" => values}}})
    end
  end

  # On Day needs a date that parses and a zone that loads. Otherwise the row
  # filters by nothing. The form shows an error for it (`cast_row_value/4`), and
  # the list drops such a row from a link.
  defp build_row(
         %__MODULE__{field_name: field_name, operator: "on", value: value},
         timezone,
         _fields
       )
       when is_binary(field_name) do
    case LocalDatetime.day_range(value, timezone) do
      {:ok, from, to} -> at(field_name, %{"gte" => from, "lt" => to})
      :error -> nil
    end
  end

  # Has Any Of uses Ash's `intersects/2`, which AshPostgres runs as `&&`.
  defp build_row(
         %__MODULE__{field_name: field_name, operator: "has_any", value: value},
         _timezone,
         _fields
       )
       when is_binary(field_name) do
    case value |> List.wrap() |> Enum.filter(&has_value?/1) do
      [] -> nil
      values -> at(field_name, %{"intersects" => values})
    end
  end

  defp build_row(
         %__MODULE__{field_name: field_name, operator: "not_contains", value: value},
         _timezone,
         _fields
       )
       when is_binary(field_name) and is_binary(value) and value != "" do
    on(field_name, &%{"not" => %{&1 => %{"contains" => value}}})
  end

  defp build_row(
         %__MODULE__{field_name: field_name, operator: operator, value: value},
         _timezone,
         _fields
       )
       when is_binary(field_name) and operator in ["starts_with", "ends_with"] and
              is_binary(value) and value != "" do
    # Ash's own predicates, not `like`, which would read `%` and `_` in the
    # value as wildcards.
    at(field_name, %{"string_#{operator}" => value})
  end

  # A `Money` is compared by amount, and only with rows in the same currency,
  # because AshMoney raises when the currencies differ. The form keeps each row
  # with its currency (`with_currencies/2`). A bare `10` from a hand-typed link
  # gets the field's default currency, or the locale's. A value that does not
  # cast is left for the read to refuse.
  defp build_row(
         %__MODULE__{field_name: field_name, operator: operator, value: value},
         _timezone,
         fields
       )
       when is_binary(field_name) and operator in @money_operators and not is_nil(value) and
              value != "" and not is_list(value) do
    with %FilterField{field: field} <- fields[field_name],
         true <- money?(field),
         {:ok, %{currency: currency, amount: amount}} <- cast_value(field, value) do
      on(field_name, fn _name -> money(field.name, operator, to_string(currency), amount) end)
    else
      _ -> at(field_name, %{operator => value})
    end
  end

  defp build_row(
         %__MODULE__{field_name: field_name, operator: operator, value: value},
         _timezone,
         _fields
       )
       when is_binary(field_name) and is_binary(operator) and not is_nil(value) and value != "" do
    at(field_name, %{operator => value})
  end

  defp build_row(%__MODULE__{}, _timezone, _fields), do: nil

  defp at(field_name, predicate), do: on(field_name, &%{&1 => predicate})

  # Wraps `statement` for the row's field. A related field such as
  # `"brand.name"` is asked inside `exists(brand, ...)`, so the brand's read
  # policies apply only to that row of the filter. A nested reference would drop
  # rows without a readable brand even from an `or`. An unknown relationship
  # name is left for the read to refuse.
  defp on(field_name, statement) do
    case String.split(field_name, ".", parts: 2) do
      [name] ->
        statement.(name)

      [relationship, name] ->
        case FilterField.known_atom(relationship) do
          relationship when is_atom(relationship) ->
            Ash.Query.Exists.new([relationship], statement.(name))

          relationship ->
            %{relationship => statement.(name)}
        end
    end
  end

  # Compares a `Money` field's amount on rows in `currency`. Not Equal also
  # keeps rows in another currency.
  defp money(name, "not_equals", currency, amount),
    do: expr(not (^money(name, "equals", currency, amount)))

  defp money(name, operator, currency, amount) do
    expr(
      type(get_path(^ref(name), [:currency]), :string) == ^currency and
        ^amount(expr(get_path(^ref(name), [:amount])), operator, amount)
    )
  end

  defp amount(held, "equals", amount), do: expr(^held == ^amount)
  defp amount(held, "gt", amount), do: expr(^held > ^amount)
  defp amount(held, "gte", amount), do: expr(^held >= ^amount)
  defp amount(held, "lt", amount), do: expr(^held < ^amount)
  defp amount(held, "lte", amount), do: expr(^held <= ^amount)

  # Whether a field has no value: `nil`, or its type's empty value.
  defp blank(name, nil), do: %{name => %{"is_nil" => true}}

  defp blank(name, empty),
    do: %{"or" => [%{name => %{"is_nil" => true}}, %{name => %{"eq" => empty}}]}

  defp filled(name, nil), do: %{name => %{"is_nil" => false}}

  defp filled(name, empty),
    do: %{"and" => [%{name => %{"is_nil" => false}}, %{name => %{"not_eq" => empty}}]}

  # The empty value of a type besides `nil`: `""` for a string and `[]` for a
  # list.
  defp empty_value({:array, _type}), do: []

  defp empty_value(type) do
    type = Ash.Type.get_type(type)

    cond do
      type in @string_types -> ""
      Ash.Type.NewType.new_type?(type) -> empty_value(Ash.Type.NewType.subtype_of(type))
      true -> nil
    end
  end

  @doc """
  A row's value as written: a link's can be any JSON, and a list, as Any Of
  takes, reads as its values joined by commas rather than as iodata, which
  raises for most lists.
  """
  def as_written(value) when is_binary(value), do: value
  def as_written(value) when is_list(value), do: Enum.map_join(value, ", ", &as_written/1)
  def as_written(value) when is_number(value) or is_atom(value), do: to_string(value)
  def as_written(value), do: inspect(value)

  @doc """
  The fields `filter` names, as `filterable:` names them: `:code` for
  `"code"`, `{:brand, :name}` for `"brand.name"`. A name that is no atom the
  application knows, or that has more than two parts, is left out, so a row
  on it is one no field is offered for.
  """
  def named_specs(%__MODULE__{} = filter),
    do: filter |> field_names() |> Enum.flat_map(&named_spec/1)

  defp named_spec(name) when is_binary(name) do
    case String.split(name, ".") do
      [field] ->
        [String.to_existing_atom(field)]

      [relationship, field] ->
        [{String.to_existing_atom(relationship), String.to_existing_atom(field)}]

      _longer ->
        []
    end
  rescue
    ArgumentError -> []
  end

  defp named_spec(_name), do: []

  @doc """
  The field names `filter` names anywhere in its tree, once each, without the
  values it compares them with.
  """
  def field_names(%__MODULE__{} = filter),
    do:
      filter |> leaves() |> Enum.map(& &1.field_name) |> Enum.filter(&is_binary/1) |> Enum.uniq()

  @doc """
  The values `filter` compares its fields with, anywhere in its tree, as the
  strings they were typed as, each of a list's on its own.
  """
  def values(%__MODULE__{} = filter) do
    for %{value: value} <- leaves(filter),
        value <- List.wrap(value),
        is_binary(value) or is_number(value),
        value = to_string(value),
        value != "",
        uniq: true,
        do: value
  end

  @doc """
  Whether the form shows `node` as a group: one holding nodes, or one whose
  rows were all removed. A node naming a field with `children: []`, as a link
  can write one, is a row, as `leaves/1` and `build_ash_filter/2` read it.
  """
  def group?(%__MODULE__{children: [_ | _]}), do: true
  def group?(%__MODULE__{children: [], field_name: nil}), do: true
  def group?(%__MODULE__{}), do: false

  @doc """
  The rows of `filter`'s tree, in order. A node with children is a group, and
  one without is a row, `children: []` included, as `build_ash_filter/2` reads
  it.
  """
  def leaves(%__MODULE__{children: [_ | _] = children}),
    do: Enum.flat_map(children, &leaves/1)

  def leaves(%__MODULE__{} = leaf), do: [leaf]

  @doc """
  `filter` as the text a link carries it as: JSON, then base64.
  """
  def to_string!(%__MODULE__{} = filter),
    do: filter |> JSON.encode!() |> :base64.encode()

  # A node as a link writes it: without `uuid`, and without `children` or `path`
  # when they are empty.
  defimpl JSON.Encoder do
    def encode(filter, encoder) do
      filter
      |> Map.from_struct()
      |> Map.delete(:uuid)
      |> Map.reject(fn {key, value} -> key in [:children, :path] and is_nil(value) end)
      |> encoder.(encoder)
    end
  end

  # Limits on a filter from a link: its text size, its rows, its nesting depth
  # and the values of one row. Any visitor can send a filter over the socket,
  # and each row costs the page and the database.
  @max_encoded_bytes 8_192
  @max_rows 50
  @max_depth 5
  @max_values 100

  @doc """
  Decodes what `to_string!/1` wrote, or `nil` for anything else.

  The encoded form travels in the URL, so this is handed strings somebody
  truncated or invented, and base64 over JSON over field names is three layers
  to be wrong at. All three mean one thing to the caller: it has not been told
  what to filter by.

  Only those three are answered, so a bug in `from_map/1` still surfaces rather
  than becoming a silent unfiltered list. Which is why base64 is asked rather
  than rescued: `:base64.decode/1` has no error type to name — malformed input
  reaches at least four different exceptions — while `Base.decode64/1` answers
  `:error` for all of them, and still decodes the padding `to_string!/1` writes.
  """
  def from_string(filter_string) when is_binary(filter_string) do
    case decode(filter_string) do
      {:ok, filter} -> filter
      _refused -> nil
    end
  end

  @doc """
  Decodes what `to_string!/1` wrote, as `from_string/1` does, telling a
  filter past `within_bounds?/1`, `:too_large`, from text that is no filter
  at all, `:error`.
  """
  def decode(filter_string) when is_binary(filter_string) do
    cond do
      byte_size(filter_string) > @max_encoded_bytes ->
        :too_large

      filter = read(filter_string) ->
        if within_bounds?(filter), do: {:ok, filter}, else: :too_large

      true ->
        :error
    end
  end

  @doc false
  def bounds,
    do: %{
      encoded_bytes: @max_encoded_bytes,
      rows: @max_rows,
      depth: @max_depth,
      values: @max_values
    }

  @doc """
  Whether `filter` is within the bounds a list reads a filter in: at most
  #{@max_rows} rows, groups nested at most #{@max_depth} deep, the root
  counted, at most #{@max_values} values in one row, and at most
  #{@max_encoded_bytes} bytes as `to_string!/1` writes it.
  """
  def within_bounds?(%__MODULE__{} = filter) do
    leaves = leaves(filter)

    length(leaves) <= @max_rows and depth(filter) <= @max_depth and
      Enum.all?(leaves, &(&1.value |> List.wrap() |> length() <= @max_values)) and
      byte_size(to_string!(filter)) <= @max_encoded_bytes
  end

  defp depth(%__MODULE__{children: [_ | _] = children}),
    do: 1 + (children |> Enum.map(&depth/1) |> Enum.max())

  defp depth(%__MODULE__{}), do: 0

  defp read(filter_string) do
    case Base.decode64(filter_string) do
      {:ok, json} -> json |> JSON.decode!() |> from_map() |> root()
      :error -> nil
    end
  rescue
    # `String.to_existing_atom/1` on a key that is not a field of this struct.
    ArgumentError -> nil
    JSON.DecodeError -> nil
  end

  # The form needs a group as root. A root that is one row becomes an And group
  # with that row.
  defp root(nil), do: nil
  defp root(%__MODULE__{children: [_ | _]} = group), do: group

  defp root(%__MODULE__{field_name: nil, children: children} = empty)
       when children in [nil, []],
       do: %__MODULE__{empty | operator: "and", children: []}

  defp root(%__MODULE__{} = row),
    do: %__MODULE__{uuid: Ash.UUID.generate(), operator: "and", children: [row]}

  # A group's operator must be `"and"` or `"or"`. Anything else means no filter.
  defp from_map(%{"children" => [_ | _] = children} = filter_map) do
    if filter_map["operator"] in @group_operators and well_formed?(filter_map),
      do: group(filter_map, children)
  end

  # Each slot must have the shape the form writes: text for the operator and
  # field name, one value or a list for the value, a list for the children and a
  # list of keys for a map row's path.
  defp from_map(%{} = filter_map) do
    if well_formed?(filter_map), do: row(filter_map)
  end

  # Valid JSON that is not a filter, such as a bare list or a number.
  defp from_map(_), do: nil

  defp well_formed?(filter_map) do
    text?(filter_map["operator"]) and text?(filter_map["field_name"]) and
      value?(filter_map["value"]) and
      (is_nil(filter_map["children"]) or is_list(filter_map["children"])) and
      (is_nil(filter_map["path"]) or
         (is_list(filter_map["path"]) and Enum.all?(filter_map["path"], &is_binary/1)))
  end

  defp text?(value), do: is_nil(value) or is_binary(value)

  defp group(filter_map, children) do
    filter_map
    |> Map.put("uuid", Ash.UUID.generate())
    |> Map.put("children", children |> Enum.map(&from_map/1) |> Enum.reject(&is_nil/1))
    |> Enum.into(%{}, fn {key, val} -> {String.to_existing_atom(key), val} end)
    |> then(&struct(__MODULE__, &1))
  end

  defp row(filter_map) do
    filter_map
    |> Map.put("uuid", Ash.UUID.generate())
    |> Enum.into(%{}, fn {key, val} -> {String.to_existing_atom(key), val} end)
    |> then(&struct(__MODULE__, &1))
  end
end
