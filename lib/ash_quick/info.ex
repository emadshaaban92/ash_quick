defmodule AshQuick.Info do
  @moduledoc """
  Reads what a resource declares in its `ash_quick` block.

  AshQuick's pages work with any resource, so they ask the resource through
  these functions. "Display", "Lookup", "Activation", "Versioning" and
  "Bookkeeping" in `AshQuick` describe the sections themselves.

  ## Display label

  `display_label/1` returns the field a record is labelled by, and
  `display_value/1` reads it from a record.

  A resource with the extension always has a label field: the one it
  declares, or else `:display_name` or `:name`, picked when the resource
  compiles. A resource without the extension has none, and
  `display_label/1` raises for it. A QuickView over such a resource does not
  compile.

  ## Lookup

  `lookup_action/1` returns the read action a search runs through, and
  `lookup_search_argument/1` the argument that takes the search text. Both
  have defaults (`:index` and `:search`), so the result is the declaration
  or its default. Both raise for a resource without the extension.

  ## The `:id` attribute

  No function here reads `:id`, but every page does. A list row's DOM ids
  are built from it, row actions send it back to name the record, and a
  details route is `/<path>/:id`. So a resource with the extension must have
  an `:id` attribute that addresses one row, or it does not compile:

    * `:id` is the primary key, or
    * the resource declares an identity over it, such as
      `identity :unique_id, [:id]`.

  The `:id` must be unique because a details page reads `id == ^id` with
  `Ash.read_one/2`, so a repeated id shows "not found". A row action takes
  the first row on the page with that `:id`, so it could act on the wrong
  row.

  `:id` does not have to be a uuid. A join resource with a composite key
  either gains an `:id` or does not use the extension.

  An embedded resource should not use the extension. It is a field of
  another record, with no route and no row actions. One that does use it
  must define an `:id` of its own.

  ## Activation and versioning

  `activation/1` and `versioning/1` return what the resource declared. They
  never look for an `:active` or a `:version` attribute, because another
  extension may define those names for its own use.

  ## Bookkeeping

  `bookkeeping/1` says which of `inserted_at`, `updated_at`, `inserted_by`
  and `updated_by` a resource has. `timestamp_fields/1`, `actor_fields/1`
  and `actor_attributes/1` return them as lists, and `inserted_at_field/1`
  and the three functions like it return one at a time.

  A resource whose declaration does not match its real fields does not
  compile. So these results are facts about the resource, and
  `AshQuick.Config.versioning_ignored_attributes/1` is built from them.
  With a wrong declaration, a write that changes nothing would raise the
  optimistic lock's version.
  """

  alias AshQuick.Bookkeeping.Declaration
  alias AshQuick.Lookup.Declaration, as: LookupDeclaration

  @doc """
  The field a record of `resource` is labelled by.

  It is always a field the resource defines, so a query has one field to
  select or load.

  Raises for a resource without the extension. A QuickView over such a
  resource does not compile. But a QuickView does not check the resources
  its relationships point at when it compiles. `mix ash_quick.check`
  reports a resource without the extension, or cover those with a test of
  your own.
  """
  def display_label(resource) do
    declared_label(resource) ||
      raise ArgumentError, """
      #{inspect(resource)} does not carry the AshQuick extension, so nothing has \
      resolved what one of its records is called.

      Add it to the resource:

          use Ash.Resource,
            extensions: [AshQuick, ...]
      """
  end

  @doc """
  The label of `record`, or `nil` when there is none to show.

  The query must have selected or loaded the label field.

  This function never raises. It returns `nil` for:

    * anything that is not a record of a resource with the extension, such
      as a `Money` or `nil`
    * a label field that holds `nil`, an `Ash.NotLoaded` or an
      `Ash.ForbiddenField`

  A caller then shows something else, such as the record's id.

  A `sensitive?` label field gives the fixed text `"********"`, never its
  value. Every title, picker option, link and name AshQuick shows comes
  from this function, and no other function reads the raw label. So no
  page can show the value by mistake.

      iex> AshQuick.Info.display_value(nil)
      nil
  """
  def display_value(%resource{} = record) do
    case declared_label(resource) do
      nil -> nil
      label -> record |> Map.get(label) |> to_label() |> redact(resource, label)
    end
  end

  def display_value(_record), do: nil

  @doc """
  The field shown beside the label of `resource` to tell two records with
  the same label apart, or `nil` when the resource declares none.

  Where it is loaded:

    * A details page loads it with its writers and with each record its
      fields link to.
    * A relationship picker loads it with its options and with the records
      an update form has picked.
    * The Live Users page and the impersonation banner read it from the
      actor in your scope. So load a calculated hint there yourself.
    * A list loads only the label. Code that shows the hint in a list loads
      it itself.
  """
  def display_hint(resource) do
    if Ash.Resource.Info.resource?(resource) do
      Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :display], :hint, nil)
    end
  end

  @doc """
  The hint of `record`, or `nil`.

  Like `display_value/1`, it never raises. It is `nil` for a hint that a
  field policy hides, that is blank, or that was not loaded. A `sensitive?`
  hint field gives `"********"`. See `display_hint/1` for where the hint is
  loaded.

      iex> AshQuick.Info.display_hint_value(nil)
      nil
  """
  def display_hint_value(%resource{} = record) do
    case display_hint(resource) do
      nil -> nil
      hint -> record |> Map.get(hint) |> to_label() |> blank_to_nil() |> redact(resource, hint)
    end
  end

  def display_hint_value(_record), do: nil

  @doc false
  # How a `sensitive?` value is shown. One fixed mask, so the length does not
  # leak.
  def mask(_value), do: "********"

  @doc false
  # Whether `field` of `resource` is `sensitive?`.
  def sensitive?(resource, field) do
    Ash.Resource.Info.resource?(resource) and
      match?(%{sensitive?: true}, Ash.Resource.Info.field(resource, field))
  end

  defp redact(nil, _resource, _field), do: nil

  defp redact(text, resource, field),
    do: if(sensitive?(resource, field), do: mask(text), else: text)

  @doc """
  The `display` path `resource` declared, or `nil`.

  This is the declaration only. `AshQuick.Nav.Info.details_path/2` also
  looks in the router and asks the reader's access control.
  """
  def display_path(resource) do
    if Ash.Resource.Info.resource?(resource) do
      Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :display], :path, nil)
    end
  end

  @doc """
  The update actions `resource` lists under
  `ash_quick do liveness do quiet [...] end end`. They are not published
  when they change nothing.

  `[]` for a resource that lists none.
  """
  def quiet(resource) do
    Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :liveness], :quiet, [])
  end

  @doc """
  Whether `resource` lists `action_name` under
  `ash_quick do forms do full_page [...] end end`, so that it opens as a
  page of its own and not in the action modal.

  `false` for anything that is not a resource.

      iex> AshQuick.Info.full_page?(String, :create)
      false
  """
  def full_page?(resource, action_name) do
    Ash.Resource.Info.resource?(resource) and
      action_name in Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :forms], :full_page, [])
  end

  @doc """
  The read action a search over `resource` runs through.

  The list page, its export and every picker that points at this resource
  use it. A QuickView's `list: [default_action: ...]` replaces it for that
  page's list.

  Raises for a resource without the extension, like `display_label/1`.
  """
  def lookup_action(resource), do: lookup_option(resource, &LookupDeclaration.action/1)

  @doc """
  The argument of `lookup_action/1` that takes the search text.

  Callers pass `nil` when there is nothing to search for.
  """
  def lookup_search_argument(resource),
    do: lookup_option(resource, &LookupDeclaration.search_argument/1)

  @doc """
  What `resource` declared under `ash_quick do activation do ... end end`, or
  `nil` when activation is off.

  The result is a map with the names in use: `:attribute`,
  `:activate_action` and `:deactivate_action`.

  A resource can have an `:active` attribute without activation, so always
  ask here and do not look for the attribute.
  """
  def activation(resource) do
    if enabled?(resource) do
      %{
        attribute: get_activation(resource, :attribute, :active),
        activate_action: get_activation(resource, :activate_action, :activate),
        deactivate_action: get_activation(resource, :deactivate_action, :deactivate)
      }
    end
  end

  @doc """
  Whether `resource` declared activation.
  """
  def activation?(resource), do: not is_nil(activation(resource))

  @doc """
  Whether `record` is deactivated. `false` for a record of a resource
  without activation, and for anything that is not a struct.

  A record whose attribute holds `nil` counts as inactive.

      iex> AshQuick.Info.inactive?(nil)
      false
  """
  def inactive?(%resource{} = record) do
    case activation(resource) do
      nil -> false
      %{attribute: attribute} -> !Map.get(record, attribute)
    end
  end

  def inactive?(_record), do: false

  @doc """
  What `resource` declared under `ash_quick do versioning do ... end end`, or
  `nil` when versioning is off or the resource does not have the extension.

  The result is a map with the `:attribute` in use. Versioning is on by
  default, so a resource with the extension that declares nothing still
  gets `%{attribute: :version}`.

      iex> AshQuick.Info.versioning(String)
      nil
  """
  def versioning(resource) do
    if versioning_enabled?(resource) do
      %{attribute: AshQuick.Versioning.Declaration.attribute(resource)}
    end
  end

  @doc """
  Whether updates and destroys of `resource` use the optimistic lock.
  """
  def versioning?(resource), do: not is_nil(versioning(resource))

  @doc """
  The attribute that holds the lock counter of `resource`, or `nil` when it
  has no lock.

  The resource chooses the name, so read it here and do not assume
  `:version`.
  """
  def versioning_attribute(resource) do
    case versioning(resource) do
      nil -> nil
      %{attribute: attribute} -> attribute
    end
  end

  @doc """
  What `resource` declared under `ash_quick do bookkeeping do ... end end`, or
  `nil` when it does not have the extension.

  The result is a map with all four keys: `:inserted_at`, `:updated_at`,
  `:inserted_by` and `:updated_by`. Each holds the field's name, or `nil`
  where the resource declared `false`.

  A resource whose declaration does not match its fields does not compile,
  so the map says what the resource really has.

      iex> AshQuick.Info.bookkeeping(String)
      nil
  """
  def bookkeeping(resource) do
    if declared?(resource) do
      Map.new(
        Declaration.timestamps() ++ Declaration.actors(),
        &{&1, Declaration.field(resource, &1)}
      )
    end
  end

  @doc """
  The timestamp attributes of `resource`: `inserted_at` first, then
  `updated_at`. `[]` for a resource with neither, or without the extension.

      iex> AshQuick.Info.timestamp_fields(String)
      []
  """
  def timestamp_fields(resource), do: fields(resource, Declaration.timestamps())

  @doc """
  The actor **relationships** of `resource`: `inserted_by` first, then
  `updated_by`.

  These are relationship names. For the attributes behind them, see
  `actor_attributes/1`.
  """
  def actor_fields(resource), do: fields(resource, Declaration.actors())

  @doc """
  The source attributes of the `actor_fields/1` relationships, such as
  `:inserted_by_id` and `:updated_by_id`.

  They are read from the relationships, so a `belongs_to` with
  `define_attribute? false` over a hand-written attribute gives that
  attribute.
  """
  def actor_attributes(resource) do
    resource
    |> actor_fields()
    |> Enum.map(&Ash.Resource.Info.relationship(resource, &1))
    |> Enum.reject(&is_nil/1)
    |> Enum.map(& &1.source_attribute)
  end

  @doc """
  The attribute that holds when a record was created, or `nil`.
  """
  def inserted_at_field(resource), do: bookkeeping_field(resource, :inserted_at)

  @doc """
  The attribute that holds when a record was last written, or `nil`.
  """
  def updated_at_field(resource), do: bookkeeping_field(resource, :updated_at)

  @doc """
  The relationship to the actor that created a record, or `nil`.
  """
  def inserted_by_field(resource), do: bookkeeping_field(resource, :inserted_by)

  @doc """
  The relationship to the actor that last wrote a record, or `nil`.
  """
  def updated_by_field(resource), do: bookkeeping_field(resource, :updated_by)

  defp bookkeeping_field(resource, key) do
    case bookkeeping(resource) do
      nil -> nil
      declared -> Map.fetch!(declared, key)
    end
  end

  defp fields(resource, keys) do
    case bookkeeping(resource) do
      nil -> []
      declared -> keys |> Enum.map(&Map.fetch!(declared, &1)) |> Enum.reject(&is_nil/1)
    end
  end

  # Spark returns a section's defaults for any module, so the extension is
  # checked first.
  defp declared?(resource) do
    Ash.Resource.Info.resource?(resource) and AshQuick in Spark.extensions(resource)
  end

  defp versioning_enabled?(resource) do
    Ash.Resource.Info.resource?(resource) and
      AshQuick in Spark.extensions(resource) and
      AshQuick.Versioning.Declaration.enabled?(resource)
  end

  defp enabled?(resource) do
    Ash.Resource.Info.resource?(resource) and
      get_activation(resource, :enabled?, false)
  end

  defp get_activation(resource, option, default) do
    Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :activation], option, default)
  end

  # The default comes from `AshQuick.Lookup.Declaration`, because Spark returns
  # nothing for a section the resource never entered.
  defp lookup_option(resource, reader) do
    if Ash.Resource.Info.resource?(resource) and AshQuick in Spark.extensions(resource) do
      reader.(resource)
    else
      raise ArgumentError, """
      #{inspect(resource)} does not carry the AshQuick extension, so nothing has \
      declared which of its actions a search runs through.

      Add it to the resource:

          use Ash.Resource,
            extensions: [AshQuick, ...]
      """
    end
  end

  # `nil` for anything that is not a resource with the extension.
  defp declared_label(resource) do
    if Ash.Resource.Info.resource?(resource) do
      Spark.Dsl.Extension.get_opt(resource, [:ash_quick, :display], :label, nil)
    end
  end

  # A blank hint counts as no hint.
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp to_label(nil), do: nil
  defp to_label(%Ash.NotLoaded{}), do: nil
  defp to_label(%Ash.ForbiddenField{}), do: nil
  defp to_label(value) when is_binary(value), do: value
  defp to_label(value) when is_number(value) or is_atom(value), do: to_string(value)

  defp to_label(%_{} = value) do
    if String.Chars.impl_for(value), do: to_string(value)
  end

  defp to_label(_value), do: nil
end
