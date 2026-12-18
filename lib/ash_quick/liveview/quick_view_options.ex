defmodule AshQuick.LiveView.QuickView.Options do
  @moduledoc false
  alias AshQuick.LiveView.CustomFilter
  alias AshQuick.LiveView.EnumOptions
  alias AshQuick.LiveView.QuickField
  alias AshQuick.LiveView.Utils
  alias AshQuick.Lookup.Contract
  alias Ash.Resource.Relationships.BelongsTo
  alias Ash.Resource.Relationships.ManyToMany

  @enforce_keys [:module, :resource, :domain]

  defstruct [
    :module,
    :resource,
    :domain,
    :base_filter,
    :sort_by,
    :new_action_label,
    :bulk_actions,
    load: [],
    liveness_options: [],
    filters: %{},
    sidebar: true,
    list_fields: [],
    list_sortable: [],
    list_filterable: nil,
    list_load: [],
    list_default_action: :index,
    details_fields: [],
    details_load: [],
    details_default_action: :read,
    details_featured_actions: [:update, :destroy],
    export_fields: [],
    form_widgets: %{}
  ]

  @rel_path_type {:list, {:tuple, [:atom, {:or, [:atom, {:list, {:tuple, [:atom, :atom]}}]}]}}
  @field_type {:or,
               [
                 :atom,
                 @rel_path_type,
                 {:tuple, [:atom, :string]},
                 {:tuple, [:atom, :keyword_list]},
                 {:tuple, [@rel_path_type, :string]},
                 {:tuple, [@rel_path_type, :keyword_list]}
               ]}
  @fields_type {:list, @field_type}
  @load_type {:list, {:or, [:atom, {:tuple, [:atom, :any]}]}}

  @liveness_schema [
    recursive?: [type: :boolean],
    extra_records: [type: {:fun, 1}],
    subscribe: [type: {:fun, 1}],
    refetch_window: [type: :non_neg_integer],
    pub_sub: [type: :atom]
  ]

  @list_schema [
    fields: [type: @fields_type],
    load: [type: @load_type],
    default_action: [type: :atom],
    new_action_label: [type: :string],
    bulk_actions: [type: {:or, [{:list, :any}, {:fun, 1}]}],
    sortable: [type: {:list, {:or, [:atom, {:list, {:tuple, [:atom, :any]}}]}}],
    filterable: [type: {:list, :any}]
  ]

  @form_schema [
    widgets: [type: {:map, :atom, {:fun, 1}}]
  ]

  @details_schema [
    fields: [type: @fields_type],
    load: [type: @load_type],
    default_action: [type: :atom],
    featured_actions: [type: {:list, :atom}]
  ]

  @schema NimbleOptions.new!(
            resource: [type: :atom, required: true],
            sort_by: [type: :keyword_list],
            load: [type: @load_type],
            base_filter: [type: :any],
            sidebar: [type: :boolean, default: true],
            liveness_options: [type: :keyword_list, keys: @liveness_schema],
            filters: [type: {:list, {:map, :string, :any}}],
            export_fields: [type: @fields_type],
            list: [type: :keyword_list, keys: @list_schema],
            details: [type: :keyword_list, keys: @details_schema],
            form: [type: :keyword_list, keys: @form_schema]
          )

  def new(module, resource, opts) do
    opts = NimbleOptions.validate!(opts, @schema)
    validate_extension!(module, resource)
    default_attrs = Ash.Resource.Info.attribute_names(resource)
    list_opts = opts[:list] || []
    details_opts = opts[:details] || []

    %__MODULE__{
      module: module,
      resource: resource,
      domain: Ash.Resource.Info.domain(resource),
      base_filter: opts[:base_filter],
      sort_by: opts[:sort_by],
      load: opts[:load] || [],
      liveness_options: opts[:liveness_options] || [],
      filters: opts[:filters] || %{},
      sidebar: opts[:sidebar],
      export_fields:
        normalize_fields(opts[:export_fields] || list_opts[:fields], default_attrs, resource)
    }
    |> put_list_options(list_opts, default_attrs)
    |> put_details_options(details_opts, default_attrs)
    |> put_form_options(opts[:form] || [])
    |> validate_lookups!()
    |> validate_sort_by!()
    |> put_list_sortable(list_opts[:sortable])
    |> put_list_filterable(list_opts[:filterable])
    |> validate_list_inputs!()
    |> validate_row_keys!()
    |> validate_bulk_actions!()
  end

  # A function's list is only known with a socket, so
  # `AshQuick.LiveView.BulkActions.menu/2` checks it then.
  defp validate_bulk_actions!(%__MODULE__{bulk_actions: items} = options) when is_list(items) do
    AshQuick.LiveView.BulkActions.check!(items, options)
    options
  end

  defp validate_bulk_actions!(options), do: options

  # A resource without the extension compiles but gives a label of `:id`, no
  # publications and no notifier. So the extension is required here.
  defp validate_extension!(module, resource) do
    if AshQuick not in Spark.extensions(resource) do
      raise ArgumentError, """
      #{inspect(module)} is a QuickView over #{inspect(resource)}, which does not \
      carry the AshQuick extension.

      Add it to the resource:

          use Ash.Resource,
            extensions: [AshQuick, ...]
      """
    end
  end

  # `AshQuick.Lookup.Verifier` cannot tell whether a resource needs a lookup
  # action. Here it is known what points at what.
  #
  # Checked: the list action, and every resource a picker on this page's forms
  # would search (a `belongs_to` the page can edit, or a `many_to_many` an
  # argument edits).
  defp validate_lookups!(%__MODULE__{} = options) do
    Contract.check!(
      options.resource,
      options.list_default_action,
      "#{inspect(options.module)} lists #{inspect(options.resource)} through an action AshQuick cannot search."
    )

    Enum.each(dropdown_destinations(options), fn destination ->
      Contract.check!(
        destination,
        "#{inspect(options.module)} renders a dropdown onto #{inspect(destination)}, which AshQuick cannot search."
      )
    end)

    options
  end

  # `Utils.action_fields/2` without a scope gives every field a form could
  # render. Every public create and update action is checked, because `?action=`
  # can reach any of them.
  #
  # A field with a widget is skipped: it renders no picker.
  defp dropdown_destinations(%__MODULE__{resource: resource} = options) do
    for {action, field} <- form_fields(options, [:create, :update]),
        destination = destination(field, resource, action),
        not is_nil(destination),
        uniq: true do
      destination
    end
  end

  # The fields this page's built-in inputs render on the public actions of
  # `types`. Fields drawn by a widget or a type's form input
  # (`AshQuick.FormInput`) are left out.
  defp form_fields(%__MODULE__{resource: resource} = options, types) do
    for action <- Ash.Resource.Info.public_actions(resource),
        action.type in types,
        field <- Utils.action_fields(resource, action.name),
        not is_nil(field),
        not Map.has_key?(options.form_widgets, field.name),
        not AshQuick.FormInput.named?(field),
        do: {action, field}
  end

  # A list with no fixed set of values would get the generic text input
  # (`FormView.field_input/1`'s last clause), which cannot save a list. Such a
  # field is refused here, because only the page knows which fields a widget
  # renders.
  defp validate_list_inputs!(%__MODULE__{resource: resource} = options) do
    unsaveable =
      for {action, field} <- form_fields(options, [:create, :update, :destroy]),
          unsaveable_list?(field, resource, action),
          do: {action.name, field}

    if unsaveable != [] do
      raise ArgumentError, """
      #{inspect(options.module)}'s forms would offer #{inspect(resource)} lists \
      they cannot save:

      #{Enum.map_join(unsaveable, "\n", fn {action, field} -> "  * #{inspect(action)} takes #{inspect(field.name)}, #{inspect(field.type)}" end)}

      A list with no fixed set of values to pick from gets a text input, which \
      posts one string the list refuses. For each, name the values it may hold \
      and it is picked from a select:

          constraints: [items: [one_of: [:a, :b]]]

      or type its items with an `Ash.Type.Enum`, render it with a form widget \
      that posts a list:

          form: [widgets: %{#{elem(hd(unsaveable), 1).name}: &__MODULE__.#{elem(hd(unsaveable), 1).name}_input/1}]

      or, for a list of text naming records, edit a many_to_many through it with \
      a `manage_relationship` change that looks them up by a key, and it is \
      picked from that relationship's records:

          change manage_relationship(:labels, type: :append_and_remove, value_is_key: :name)

      or leave it out of the action. A `read_only` entry that leaves it out does \
      not count: whether it leaves the field out depends on who opens the \
      form, and the page is checked for anyone.
      """
    end

    options
  end

  # AshPhoenix matches a posted row to its stored record by the primary key
  # the row posts, and by position when it posts none. A key field that is not
  # public is never drawn, so the row cannot post it. Matched by position, a
  # row can then take another stored row's record after a row above it is
  # removed, and the save writes over that record. A single related record
  # that cannot post its key is not matched at all, so the save destroys it
  # and creates a new one. A record being created has no stored rows, even
  # under a change such as `direct_control` that would edit them on an update:
  # neither a create form nor the forms AshPhoenix builds only for a new row
  # (`for_type: [:create]`) is checked.
  defp validate_row_keys!(%__MODULE__{resource: resource} = options) do
    hidden_keys =
      for action <- Ash.Resource.Info.public_actions(resource),
          action.type in [:update, :destroy],
          problem <- hidden_row_keys(AshPhoenix.Form.Auto.auto(resource, action.name), []),
          uniq: true,
          do: problem

    if hidden_keys != [] do
      raise ArgumentError, """
      #{inspect(options.module)}'s forms would edit stored rows they cannot \
      tell apart:

      #{Enum.map_join(hidden_keys, "\n", &hidden_key_line/1)}

      A row in the form posts the public fields of its primary key, and a stored \
      row is matched to its record by them. A row that posts no key is matched \
      by its place, so after a row above it is removed it would take the next \
      record and save over it. A single related record that posts no key would \
      be replaced by a new one on save. Make every primary key field of each \
      resource public. `uuid_primary_key` is public unless it says otherwise, \
      so drop `public?: false`:

          uuid_primary_key :id

      or, for a key made from the parent's id, give the resource its own public \
      `id` primary key and an identity on the old key.
      """
    end

    options
  end

  defp hidden_row_keys(forms, path) do
    for {_key, opts} <- forms,
        {source, name, _manage_opts} <- [opts[:managed_relationship]],
        {source, name} not in path,
        opts[:for_type] != [:create],
        opts = Utils.built_form_opts(opts),
        problem <-
          hidden_row_key(source, name, opts) ++
            hidden_row_keys(opts[:forms] || [], [{source, name} | path]),
        do: problem
  end

  # Only sub-forms built over stored records are matched to them.
  defp hidden_row_key(source, name, opts) do
    %{destination: destination} = Ash.Resource.Info.relationship(source, name)

    hidden =
      for field <- Ash.Resource.Info.primary_key(destination),
          not Ash.Resource.Info.attribute(destination, field).public?,
          do: field

    if hidden != [] and Keyword.has_key?(opts, :data),
      do: [{source, name, destination, hidden}],
      else: []
  end

  defp hidden_key_line({source, name, destination, hidden}) do
    "  * #{inspect(source)}.#{name} edits #{inspect(destination)}, whose key " <>
      "field#{if length(hidden) > 1, do: "s"} #{Enum.map_join(hidden, ", ", &inspect/1)} " <>
      "#{if length(hidden) > 1, do: "are", else: "is"} not public"
  end

  # The item types that reach the generic text input. An allowlist: embeds,
  # unions and managed relationships get sub-forms from AshPhoenix.
  @text_items [
    Ash.Type.String,
    Ash.Type.CiString,
    Ash.Type.Atom,
    Ash.Type.Module,
    Ash.Type.Integer,
    Ash.Type.Float,
    Ash.Type.Decimal,
    Ash.Type.Boolean,
    Ash.Type.Date,
    Ash.Type.Time,
    Ash.Type.TimeUsec,
    Ash.Type.DateTime,
    Ash.Type.UtcDatetime,
    Ash.Type.UtcDatetimeUsec,
    Ash.Type.NaiveDatetime,
    Ash.Type.Duration,
    Ash.Type.UUID,
    Ash.Type.UUIDv7,
    Ash.Type.Binary,
    Ash.Type.UrlEncodedBinary,
    AshQuick.AshTypes.Text
  ]

  # Untyped items, which a text input cannot save either, unless the action
  # manages a relationship through the argument.
  @untyped_items [Ash.Type.Map, Ash.Type.Keyword, Ash.Type.Term]

  defp unsaveable_list?(%Ash.Resource.Actions.Argument{type: {:array, item}}, _resource, _action)
       when item in [Ash.Type.UUID, Ash.Type.UUIDv7],
       do: false

  defp unsaveable_list?(%{type: {:array, item}} = field, resource, action) do
    cond do
      not is_nil(EnumOptions.kind(field)) -> false
      # A many_to_many's change looks the text up by `value_is_key`, so it gets
      # a picker.
      match?(%ManyToMany{}, Utils.argument_to_relationship(field, resource, action)) -> false
      text_item?(item) -> true
      untyped_item?(item) -> not Utils.managed_argument?(field, resource, action)
      true -> false
    end
  end

  defp unsaveable_list?(_field, _resource, _action), do: false

  defp untyped_item?(item) when item in @untyped_items, do: true

  defp untyped_item?(item) when is_atom(item) do
    Ash.Type.NewType.new_type?(item) and untyped_item?(Ash.Type.NewType.subtype_of(item))
  end

  defp untyped_item?(_item), do: false

  defp text_item?(item) when item in @text_items, do: true

  defp text_item?(item) when is_atom(item) do
    Ash.Type.NewType.new_type?(item) and text_item?(Ash.Type.NewType.subtype_of(item))
  end

  defp text_item?(_item), do: false

  defp destination(field, resource, action) do
    case Utils.argument_to_relationship(field, resource, action) do
      %BelongsTo{destination: destination} -> destination
      %ManyToMany{destination: destination} -> destination
      _ -> nil
    end
  end

  defp put_list_options(options, list_opts, default_attrs) do
    %{
      options
      | list_fields: normalize_fields(list_opts[:fields], default_attrs, options.resource),
        list_load: list_opts[:load] || [],
        list_default_action:
          list_opts[:default_action] || AshQuick.Info.lookup_action(options.resource),
        new_action_label: list_opts[:new_action_label],
        bulk_actions: list_opts[:bulk_actions]
    }
  end

  # The columns a visitor may sort by, as `?sort=` names them
  # (`QuickField.data_field/1`).
  #
  # By default every list column Ash can sort in the data layer: a public
  # attribute, expression calculation or aggregate, on the resource or through
  # public to-one relationships, and not `sensitive?`. A large resource can name
  # only the columns it has indexes for, or `[]`.
  defp put_list_sortable(%__MODULE__{} = options, nil) do
    sortable =
      for %QuickField{path: path} = field <- options.list_fields,
          sortable_path?(options.resource, path),
          uniq: true,
          do: QuickField.data_field(field)

    %{options | list_sortable: sortable}
  end

  @unsortable "is not a field Ash can sort by in the data layer, through public, " <>
                "sortable to-one relationships"

  @sensitive_sort "is `sensitive?`; the order of the rows would give it away"

  defp put_list_sortable(%__MODULE__{resource: resource} = options, sortable) do
    columns = MapSet.new(options.list_fields, &QuickField.data_field/1)

    refused =
      Enum.flat_map(sortable, fn path ->
        cond do
          not single_path?(path) ->
            [{path, "is not a field or a relationship path"}]

          not MapSet.member?(columns, QuickField.data_field(path)) ->
            [{path, "is not one of the list's fields"}]

          sensitive_path?(resource, path) ->
            [{path, @sensitive_sort}]

          not sortable_path?(resource, path) ->
            [{path, @unsortable}]

          true ->
            []
        end
      end)

    if refused != [] do
      raise ArgumentError, """
      #{inspect(options.module)} lets its list be sorted by columns it cannot be \
      sorted by:

      #{Enum.map_join(refused, "\n", fn {path, reason} -> "  * #{inspect(path)} #{reason}" end)}

      `list: [sortable: ...]` names list columns: a public attribute, aggregate \
      or expression calculation of #{inspect(resource)}, or one reached through \
      public to-one relationships, such as `[owner: :name]`, and none \
      `sensitive?`.
      """
    end

    %{options | list_sortable: sortable |> Enum.map(&QuickField.data_field/1) |> Enum.uniq()}
  end

  # The fields the filter form offers, in order, as `filterable:` names them: a
  # field name, `{relationship, field}` for a field through a belongs_to, a
  # record row's relationship (alone or as `{relationship, belongs_to}`), or
  # `:defaults`. When not set it stays `nil`, and the form offers every field of
  # the resource it supports.
  defp put_list_filterable(%__MODULE__{} = options, nil), do: options

  defp put_list_filterable(%__MODULE__{resource: resource} = options, filterable) do
    checked = Enum.map(filterable, &{&1, check_filterable(resource, &1)})
    refused = for {name, {:error, reason}} <- checked, do: {name, reason}

    if refused != [] do
      raise ArgumentError, """
      #{inspect(options.module)} lets its list be filtered by fields it cannot be \
      filtered by:

      #{Enum.map_join(refused, "\n", fn {name, reason} -> "  * #{inspect(name)} #{reason}" end)}

      `list: [filterable: ...]` names fields of #{inspect(resource)} the filter \
      offers: public, `filterable?` attributes, aggregates and calculations of \
      a type it has a row for, such as a string, number, date, boolean or a \
      fixed set of values, and no belongs_to relationship's source attribute \
      or `sensitive?` field. A field of a related resource is named through a \
      public belongs_to relationship, one hop away, as `[brand: :name]`, one \
      with a read of its destination to ask. A relationship named alone, as \
      `:brand` or `:tags`, or with a belongs_to of its destination, as \
      `[tags: :group]`, picks the related records themselves: a public \
      belongs_to, has_many or many_to_many onto an AshQuick resource with one \
      primary key and a lookup action. `:defaults` stands for the \
      fields the form offers when the option is not given.
      """
    end

    %{options | list_filterable: for({_name, {:ok, spec}} <- checked, uniq: true, do: spec)}
  end

  defp check_filterable(_resource, :defaults), do: {:ok, :defaults}

  defp check_filterable(resource, name) do
    with {:ok, spec} <- filterable_name(name) do
      if CustomFilter.filterable_field?(resource, spec),
        do: {:ok, spec},
        else: {:error, unfilterable(spec)}
    end
  end

  @too_deep "goes deeper than the filter reaches: a field one relationship away, as " <>
              "`[brand: :name]`, or a relationship's records, alone or through a belongs_to " <>
              "of its destination, as `:tags` or `[tags: :group]`"

  defp filterable_name(name) when is_atom(name), do: {:ok, name}

  defp filterable_name({relationship, name}) when is_atom(relationship) and is_atom(name),
    do: {:ok, {relationship, name}}

  defp filterable_name([{relationship, name}]) when is_atom(relationship) and is_atom(name),
    do: {:ok, {relationship, name}}

  defp filterable_name({relationship, _nested}) when is_atom(relationship),
    do: {:error, @too_deep}

  defp filterable_name([{relationship, _nested}]) when is_atom(relationship),
    do: {:error, @too_deep}

  defp filterable_name(_name), do: {:error, "is not a field name or a relationship path"}

  defp unfilterable(name) when is_atom(name),
    do:
      "is not a field the filter offers, nor a relationship whose records it picks: a " <>
        "public belongs_to, has_many or many_to_many onto an AshQuick resource with one " <>
        "primary key and a lookup action"

  defp unfilterable({relationship, name}),
    do:
      "is not a field the filter offers through #{inspect(relationship)}, which must be a " <>
        "public belongs_to relationship with a read of its destination to ask, its " <>
        "read_action or the destination's primary read, and #{inspect(name)} a field " <>
        "the filter offers on that destination, nor a public belongs_to of that " <>
        "destination whose records the filter picks"

  defp single_path?(path) when is_atom(path), do: true
  defp single_path?([{relationship, nested}]) when is_atom(relationship), do: single_path?(nested)
  defp single_path?(_path), do: false

  # A field Ash can sort in the data layer. Through a relationship, every hop
  # must be public and to-one.
  #
  # A `sensitive?` field is never sortable: the row order would leak its value.
  defp sortable_path?(resource, field) when is_atom(field),
    do:
      Ash.Resource.Info.sortable?(resource, field, include_private?: false) and
        not AshQuick.Info.sensitive?(resource, field)

  defp sortable_path?(resource, [{relationship, nested}]) do
    case Ash.Resource.Info.public_relationship(resource, relationship) do
      %{cardinality: :one, destination: destination} = relationship ->
        Map.get(relationship, :sortable?, true) and sortable_path?(destination, nested)

      _ ->
        false
    end
  end

  defp sortable_path?(_resource, _path), do: false

  # Whether `path` ends at a `sensitive?` field.
  defp sensitive_path?(resource, field) when is_atom(field),
    do: AshQuick.Info.sensitive?(resource, field)

  defp sensitive_path?(resource, [{relationship, nested}]) do
    case Ash.Resource.Info.public_relationship(resource, relationship) do
      %{cardinality: :one, destination: destination} -> sensitive_path?(destination, nested)
      _ -> false
    end
  end

  defp sensitive_path?(_resource, _path), do: false

  # `sort_by` orders every read, so a `sensitive?` field in it would leak the
  # masked value too.
  defp validate_sort_by!(%__MODULE__{sort_by: sort_by, resource: resource} = options)
       when is_list(sort_by) do
    refused = for {field, _direction} <- sort_by, sensitive_path?(resource, field), do: field

    if refused != [] do
      raise ArgumentError, """
      #{inspect(options.module)} sorts its list by `sensitive?` fields of \
      #{inspect(resource)}: #{Enum.map_join(refused, ", ", &inspect/1)}. The order of \
      the rows would give their masked values away; `sort_by:` names fields \
      that are not `sensitive?`.
      """
    end

    options
  end

  defp validate_sort_by!(options), do: options

  defp put_details_options(options, details_opts, default_attrs) do
    %{
      options
      | details_fields: normalize_fields(details_opts[:fields], default_attrs, options.resource),
        details_load: details_opts[:load] || [],
        details_default_action:
          details_opts[:default_action] || default_details_action(options.resource),
        details_featured_actions: details_opts[:featured_actions] || [:update, :destroy]
    }
  end

  defp default_details_action(resource) do
    with nil <- Ash.Resource.Info.action(resource, :read, :read),
         nil <- Ash.Resource.Info.primary_action(resource, :read) do
      :read
    else
      %{name: name} -> name
    end
  end

  # Forms have no field list, so a form widget is keyed by field name.
  defp put_form_options(options, form_opts) do
    %{options | form_widgets: form_opts[:widgets] || %{}}
  end

  defp normalize_fields(fields, default_attrs, resource) do
    (fields || default_attrs)
    |> Enum.map(&QuickField.normalize(&1, resource))
  end
end
