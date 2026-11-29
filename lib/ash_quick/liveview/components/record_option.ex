defmodule AshQuick.LiveView.Components.RecordOption do
  @moduledoc false
  # How a relationship picker draws a record option: its name (`:label`) and, on
  # a line under it, its display hint (`:hint`), so two records with the same
  # name can be told apart. The parts are marked so a test can read the name
  # alone.
  #
  # A hint is often one long word (an email), so it wraps anywhere.
  use Phoenix.Component

  attr :option, :map, required: true

  def record_option(assigns) do
    ~H"""
    <.parts option={@option} hint_class="opacity-60" />
    """
  end

  attr :option, :map, required: true

  # On the badge's own colour the hint needs more contrast than in the list.
  def record_tag(assigns) do
    ~H"""
    <.parts option={@option} hint_class="opacity-80" />
    """
  end

  attr :option, :map, required: true
  attr :hint_class, :string, required: true

  defp parts(assigns) do
    ~H"""
    <span class="flex flex-col min-w-0 text-start">
      <span data-part="label" class="wrap-anywhere">{@option.label}</span>
      <span
        :if={@option[:hint] not in [nil, ""]}
        data-part="hint"
        class={["text-xs wrap-anywhere", @hint_class]}
      >
        {@option.hint}
      </span>
    </span>
    """
  end
end
