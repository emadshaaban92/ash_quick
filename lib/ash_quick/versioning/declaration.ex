defmodule AshQuick.Versioning.Declaration do
  @moduledoc false
  # Reads what a resource declared under `ash_quick do versioning do ... end
  # end`. Works on a compiled resource and on DSL state.
  #
  # Spark returns nothing for a section the resource never entered, so the
  # defaults live here. The DSL schema reads them from here too.

  @path [:ash_quick, :versioning]
  @enabled? true
  @attribute :version

  # The shape of the lock counter. The transformer builds the attribute from
  # this and the verifier checks a resource's own against it.
  #
  # `writable?: false`, so `accept :*` cannot take a submitted `version`. The
  # lock writes it with `force_change_attribute/3`.
  @counter [
    type: :integer,
    default: 1,
    allow_nil?: false,
    always_select?: true,
    writable?: false
  ]

  def default_enabled?, do: @enabled?
  def default_attribute, do: @attribute
  def counter, do: @counter

  def enabled?(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :enabled?, @enabled?)
  end

  def attribute(dsl_or_resource) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, :attribute, @attribute)
  end
end
