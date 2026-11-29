defmodule AshQuick.Audit.Declaration do
  @moduledoc false
  # Reads what a resource declared under `ash_quick do audit do ... end end`.
  # Works on a compiled resource and on DSL state.
  #
  # Spark returns nothing for a section the resource never entered, so the
  # defaults live here. The DSL schema reads them from here too.

  @path [:ash_quick, :audit]
  @enabled? true
  @record_sensitive []
  @exclude_actions []
  @read_actions []
  @record_context []

  def default_enabled?, do: @enabled?

  def enabled?(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :enabled?, @enabled?)
  end

  @doc false
  # Whether AshQuick attaches `AshQuick.Audit.Change` to a resource's writes:
  # `enabled?`, except for the audit store and embedded resources.
  def audits?(dsl_or_resource) do
    enabled?(dsl_or_resource) and not store?(dsl_or_resource) and
      not Ash.Resource.Info.embedded?(dsl_or_resource)
  end

  # The store auditing itself would recurse.
  defp store?(dsl_or_resource) do
    module(dsl_or_resource) == store(dsl_or_resource)
  end

  defp module(dsl_state) when is_map(dsl_state) do
    Spark.Dsl.Transformer.get_persisted(dsl_state, :module)
  end

  defp module(resource) when is_atom(resource), do: resource

  @doc false
  # The resource audit rows are written to: the resource's own store, or the
  # host's configured one. Read on every write. `AshQuick.Audit.Verifier` checks
  # at compile time that one exists.
  def store(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :store, nil) ||
      AshQuick.Config.audit_resource()
  end

  def default_record_sensitive, do: @record_sensitive

  # The default matters: a resource can attach the change by hand without
  # entering the section.
  def record_sensitive(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :record_sensitive, @record_sensitive)
  end

  def default_exclude_actions, do: @exclude_actions

  def exclude_actions(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :exclude_actions, @exclude_actions)
  end

  def default_read_actions, do: @read_actions

  # The read actions whose returned records are recorded. Only used when
  # `audits?/1` is true.
  def read_actions(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :read_actions, @read_actions)
  end

  def default_record_context, do: @record_context

  # The context keys an audit row keeps besides `action_source`. The default
  # matters for the same reason as in `record_sensitive/1`.
  def record_context(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :record_context, @record_context)
  end
end
