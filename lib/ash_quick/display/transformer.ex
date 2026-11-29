defmodule AshQuick.Display.Transformer do
  @moduledoc false
  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer

  @inferred_labels [:display_name, :name]
  @labelable_fields [Ash.Resource.Attribute, Ash.Resource.Calculation, Ash.Resource.Aggregate]

  # Allows "/users" and "/admin/users". Refuses a trailing slash, "//host", a
  # query, a dynamic segment (":org_id", "*rest") and "." or ".." segments.
  @base_path ~r{\A(/(?!\.\.?(?:/|\z))[^/?#\s:*]+)+\z}

  # Runs last, so a calculation added by another extension can be the label.
  @impl true
  def after?(_), do: true

  # Resolves `label` at compile time. `AshQuick.Info` only reads the result.
  @impl true
  def transform(dsl_state) do
    with {:ok, label} <- label(dsl_state),
         :ok <- validate_hint(dsl_state),
         :ok <- validate_path(dsl_state) do
      {:ok, Transformer.set_option(dsl_state, [:ash_quick, :display], :label, label)}
    end
  end

  defp validate_hint(dsl_state) do
    case Transformer.get_option(dsl_state, [:ash_quick, :display], :hint) do
      nil ->
        :ok

      hint ->
        if labelable_field?(dsl_state, hint),
          do: :ok,
          else: {:error, unlabelable(dsl_state, :hint, hint)}
    end
  end

  # Whether a QuickView serves the path is checked by `mix ash_quick.check`,
  # because the router compiles after the resources.
  defp validate_path(dsl_state) do
    case Transformer.get_option(dsl_state, [:ash_quick, :display], :path) do
      nil ->
        :ok

      path ->
        if Regex.match?(@base_path, path) do
          :ok
        else
          {:error,
           Spark.Error.DslError.exception(
             module: Transformer.get_persisted(dsl_state, :module),
             path: [:ash_quick, :display, :path],
             message: """
             `path #{inspect(path)}` is not a QuickView base path: one or more \
             "/segment"s, with no trailing "/", no empty, "." or ".." segment, \
             no dynamic segment and no query or fragment — a record's page is \
             "<path>/:id".
             """
           )}
        end
    end
  end

  defp label(dsl_state) do
    case Transformer.get_option(dsl_state, [:ash_quick, :display], :label) do
      nil -> infer_label(dsl_state)
      declared -> validate(dsl_state, declared)
    end
  end

  # There is no fallback to `:id`: an id is not a label. A resource with no
  # label field must declare one.
  defp infer_label(dsl_state) do
    case Enum.find(@inferred_labels, &labelable_field?(dsl_state, &1)) do
      nil -> {:error, no_label_error(dsl_state)}
      label -> {:ok, label}
    end
  end

  defp no_label_error(dsl_state) do
    Spark.Error.DslError.exception(
      module: Transformer.get_persisted(dsl_state, :module),
      path: [:ash_quick, :display, :label],
      message: """
      This resource defines neither #{Enum.map_join(@inferred_labels, " nor ", &inspect/1)}, \
      so nothing has resolved what one of its records is called. A label is what \
      a relationship dropdown, a details header and a print filename show.

      Name the field it should be called by:

          ash_quick do
            display do
              label :some_field
            end
          end

      A resource with no single naming field composes one — `label` takes a \
      calculation or an aggregate as readily as an attribute:

          calculations do
            calculate :display_name, :string, expr(string_join([a.name, b.name], " — "))
          end

      A calculation named :display_name is picked up with no `display` block \
      at all.
      """
    )
  end

  defp validate(dsl_state, label) do
    if labelable_field?(dsl_state, label) do
      {:ok, label}
    else
      {:error, unlabelable(dsl_state, :label, label)}
    end
  end

  defp unlabelable(dsl_state, option, field) do
    Spark.Error.DslError.exception(
      module: Transformer.get_persisted(dsl_state, :module),
      path: [:ash_quick, :display, option],
      message:
        "`#{option} #{inspect(field)}` names no attribute, calculation or aggregate on this resource."
    )
  end

  # A relationship holds a struct, so it cannot be a label.
  defp labelable_field?(dsl_state, field) do
    case Ash.Resource.Info.field(dsl_state, field) do
      %struct{} -> struct in @labelable_fields
      _ -> false
    end
  end
end
