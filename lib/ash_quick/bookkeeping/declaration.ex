defmodule AshQuick.Bookkeeping.Declaration do
  @moduledoc false
  # Reads what a resource declared under `ash_quick do bookkeeping do ... end
  # end`. Works on a compiled resource and on DSL state.
  #
  # Spark returns nothing for a section the resource never entered, so the
  # defaults live here. The DSL schema reads them from here too.

  @path [:ash_quick, :bookkeeping]
  @defaults [
    inserted_at: :inserted_at,
    updated_at: :updated_at,
    inserted_by: :inserted_by,
    updated_by: :updated_by
  ]

  # The timestamps name attributes and the actors name relationships.
  @timestamps [:inserted_at, :updated_at]
  @actors [:inserted_by, :updated_by]

  def defaults, do: @defaults
  def timestamps, do: @timestamps
  def actors, do: @actors

  def default(key), do: Keyword.fetch!(@defaults, key)

  @doc false
  # The declared name, or `nil` when the field is declared absent (`false`).
  def field(dsl_or_resource, key) do
    case Spark.Dsl.Extension.get_opt(dsl_or_resource, @path, key, default(key)) do
      false -> nil
      name -> name
    end
  end

  @doc false
  # Whether a relationship to `destination` points at the actor resource. The
  # name does not decide: `belongs_to :inserted_by, Seller` is not an actor
  # field.
  def actor_destination?(destination), do: destination == AshQuick.Config.actor_resource()
end
