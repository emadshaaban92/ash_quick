defmodule AshQuick.Lookup.Declaration do
  @moduledoc false
  # Reads what a resource declared under `ash_quick do lookup do ... end end`.
  # Works on a compiled resource and on DSL state.
  #
  # Spark returns nothing for a section the resource never entered, so the
  # defaults live here. The DSL schema reads them from here too.

  @path [:ash_quick, :lookup]
  @action :index
  @search_argument :search

  def default_action, do: @action
  def default_search_argument, do: @search_argument

  def action(dsl_or_resource), do: get(dsl_or_resource, :action, @action)

  def search_argument(dsl_or_resource),
    do: get(dsl_or_resource, :search_argument, @search_argument)

  @doc false
  # Whether the resource entered the section. `AshQuick.Lookup.Verifier` only
  # checks a resource that did.
  def declared?(dsl_or_resource) do
    Enum.any?([:action, :search_argument], &(not is_nil(get(dsl_or_resource, &1, nil))))
  end

  defp get(dsl_or_resource, option, default) do
    Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, option, default)
  end
end
