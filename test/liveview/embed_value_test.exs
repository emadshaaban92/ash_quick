defmodule AshQuick.LiveView.EmbedValueTest do
  @moduledoc """
  How an embedded resource's value reads as a plain map, and how a field
  holding one is drawn.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias AshQuick.AshTypes.Attachment
  alias AshQuick.LiveView.Components.FieldValue
  alias AshQuick.LiveView.EmbedValue

  defmodule Part do
    @moduledoc false
    use Ash.Resource, data_layer: :embedded

    attributes do
      attribute :name, :string, public?: true
      attribute :serial, :string, public?: true, sensitive?: true
    end
  end

  defmodule Box do
    @moduledoc false
    use Ash.Resource, data_layer: :embedded

    attributes do
      attribute :name, :string, public?: true
      attribute :pin, :string, public?: true, sensitive?: true
      attribute :packed_on, :date, public?: true
      attribute :note, :string
      attribute :part, Part, public?: true
      attribute :parts, {:array, Part}, public?: true

      attribute :label, :union,
        public?: true,
        constraints: [types: [part: [type: Part], text: [type: :string]]]

      attribute :photo, Attachment,
        public?: true,
        constraints: [visibility: :private, accepts: [:image]]
    end
  end

  defmodule Tally do
    @moduledoc false
    use Ash.Resource, data_layer: :embedded

    attributes do
      attribute :count, :integer, public?: true
      attribute :sizes, {:array, :float}, public?: true
      attribute :meta, :map, public?: true
    end
  end

  @redacted "**redacted**"

  defp part, do: %Part{name: "Lid", serial: "serial-zq"}

  describe "embed?/1" do
    test "is an embed, or a list of them" do
      assert EmbedValue.embed?(part())
      assert EmbedValue.embed?([part()])

      refute EmbedValue.embed?([])
      refute EmbedValue.embed?(%{"name" => "Lid"})
      refute EmbedValue.embed?(~D[2026-11-02])
      refute EmbedValue.embed?(["Lid"])
      refute EmbedValue.embed?(nil)
    end
  end

  describe "plain/1" do
    test "marks a number of a numeric attribute, and leaves one of a map bare" do
      tally = %Tally{count: 2026, sizes: [1.5], meta: %{"year" => 2026}}

      assert EmbedValue.plain(tally) == %{
               "count" => %EmbedValue.Number{value: 2026},
               "sizes" => [%EmbedValue.Number{value: 1.5}],
               "meta" => %{"year" => 2026}
             }

      assert tally |> EmbedValue.plain() |> AshQuick.LiveView.StoredMap.json() ==
               ~s({"count":2026,"meta":{"year":2026},"sizes":[1.5]})
    end

    test "keys the public attributes by name, and leaves out a private one" do
      assert EmbedValue.plain(%Box{name: "Crate", packed_on: ~D[2026-11-02], note: "internal"}) ==
               %{
                 "name" => "Crate",
                 "pin" => nil,
                 "packed_on" => ~D[2026-11-02],
                 "part" => nil,
                 "parts" => nil,
                 "label" => nil,
                 "photo" => nil
               }
    end

    test "masks a sensitive attribute at any depth, and leaves an empty one empty" do
      box = %Box{pin: "pin-zq", part: part(), parts: [part(), %Part{name: "Base"}]}

      assert %{
               "pin" => @redacted,
               "part" => %{"name" => "Lid", "serial" => @redacted},
               "parts" => [
                 %{"name" => "Lid", "serial" => @redacted},
                 %{"name" => "Base", "serial" => nil}
               ]
             } = EmbedValue.plain(box)
    end

    test "reads a union as the value it holds" do
      assert %{"label" => "Fragile"} =
               EmbedValue.plain(%Box{label: %Ash.Union{type: :text, value: "Fragile"}})

      assert %{"label" => %{"name" => "Lid", "serial" => @redacted}} =
               EmbedValue.plain(%Box{label: %Ash.Union{type: :part, value: part()}})
    end

    test "names an attachment by its file" do
      photo = %Attachment.Value{key: "private/a/b.png", original_filename: "lid.png"}

      assert %{"photo" => "lid.png"} = EmbedValue.plain(%Box{photo: photo})
    end

    test "maps each item of a list" do
      assert [%{"name" => "Lid", "serial" => @redacted}] = EmbedValue.plain([part()])
    end
  end

  describe "a field that holds an embed" do
    test "a list cell reads its attributes on one line, the sensitive one masked" do
      html = render(part(), :cell)

      assert html =~ ~s(data-stored-map="cell")
      assert html =~ "Lid"
      assert html =~ "********"
      refute html =~ "serial-zq"
    end

    test "a list cell counts a list of them" do
      html = render([part(), part()], :cell)

      assert html =~ "2 items"
      refute html =~ "serial-zq"
    end

    test "a details page spells it out as a tree, with no secret in its Raw JSON" do
      html = render(%Box{name: "Crate", pin: "pin-zq", part: part()}, :details)

      assert html =~ ~s(data-stored-map="details")
      assert html =~ "Lid"
      assert html =~ @redacted
      refute html =~ "pin-zq"
      refute html =~ "serial-zq"
    end
  end

  defp render(value, view) do
    render_component(&FieldValue.field_value/1,
      value: value,
      path: [],
      ash_field: nil,
      view: view,
      dom_id: "box"
    )
  end
end
