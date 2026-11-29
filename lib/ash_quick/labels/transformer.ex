defmodule AshQuick.Labels.Transformer do
  @moduledoc false
  # Persists a resource's labels as one map, so drawing a label is a lookup:
  # `name => label`, and `{name, value} => label` for a value. Help texts are
  # kept as `{name, action} => text`, with a nil `action` for every form.
  # `AshQuick.Labels.Verifier` checks them.

  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer

  @impl true
  def transform(dsl_state) do
    entities = Transformer.get_entities(dsl_state, [:ash_quick, :labels])

    labels =
      for %AshQuick.Labels.Label{name: name, value: value, label: label} <- entities,
          into: %{},
          do: if(is_nil(value), do: {name, label}, else: {{name, value}, label})

    help =
      for %AshQuick.Labels.Help{name: name, help: help, action: action} <- entities,
          into: %{},
          do: {{name, action}, help}

    {:ok,
     dsl_state
     |> Transformer.persist(:ash_quick_labels, labels)
     |> Transformer.persist(:ash_quick_help, help)}
  end
end
