defmodule AshQuick.LiveView.QuickViewLookupTest do
  @moduledoc """
  The half of the lookup contract `AshQuick.Lookup.Verifier` deliberately
  cannot enforce: that an action a QuickView actually reaches through *exists*.

  Absence cannot be judged at the resource, because whether a resource needs a
  lookup action is not a fact about the resource — it is a fact about what
  points at it. A line item or a join row carries the extension and has no
  `:index`, and is correct as it stands: nothing lists it and no form renders a
  dropdown onto it.

  So the demand is made here, while the QuickView compiles, where what points
  at what is known. Two readers are held to it — the action this page lists and
  exports through, and every resource a dropdown on one of its forms would
  search. The second is the one that fails silently otherwise: the destination
  is a resource nobody was editing, the crash surfaces on someone else's page,
  and it surfaces the first time a user opens the dropdown rather than at
  compile time.

  `Options.new/3` runs in the QuickView's module body, so a failure is a
  compile error and there is no page to drive. These probe it directly: a
  QuickView that failed to compile serves no request.

  One kind of dropdown escapes that check entirely, and the last block covers
  it. `BelongsToInput` and `HasManyInput` are plain live components, so a
  template outside a QuickView — a hand-written page, a layout's tenant
  switcher — can point one at any destination it likes. Nothing at compile time
  walks a `.heex` to find them, so they are held to the same contract at the
  open, through `Utils.lookup_action!/1`.
  """
  use ExUnit.Case, async: true

  alias AshQuick.LiveView.QuickView.Options
  alias AshQuick.LiveView.Utils

  alias AshQuick.Test.Lookup.{
    OtherName,
    PointsAtNoExtension,
    PointsAtOtherName,
    Searchable,
    Unlisted
  }

  defp options!(resource, opts \\ []) do
    Options.new(__MODULE__.SomeQuickView, resource, Keyword.put(opts, :resource, resource))
  end

  test "a dropdown onto a resource with no lookup action does not compile" do
    # `Searchable` itself can be listed. The failure is about the resource at
    # the other end of a relationship its create form renders, which no test of
    # the resource alone could show.
    message = Exception.message(assert_raise(ArgumentError, fn -> options!(Searchable) end))

    assert message =~ "renders a dropdown onto"
    assert message =~ "Unlisted"
    assert message =~ "defines no :index action"

    # The message has to name the fix at the destination, since that is the file
    # the reader has to open and it is not the one they were editing.
    assert message =~ "read :index do"
    assert message =~ "argument :search, :string"
  end

  test "the resource a page lists through is held to the same contract" do
    # The list and export path, which resolves its action from the same
    # declaration and passes the same argument.
    message = Exception.message(assert_raise(ArgumentError, fn -> options!(Unlisted) end))

    assert message =~ "lists"
    assert message =~ "Unlisted"
    assert message =~ "defines no :index action"
  end

  test "a per-view default_action override is what gets checked" do
    # `list: [default_action: ...]` says what this one page lists, so the
    # override must satisfy the contract, not the resource's declaration.
    message =
      Exception.message(
        assert_raise(ArgumentError, fn ->
          options!(Searchable, list: [default_action: :create])
        end)
      )

    assert message =~ "is a create action, not a read"
  end

  test "a dropdown destination is resolved through its own declaration, not :index" do
    # The destination satisfies the contract under `:search_them` and has no
    # `:index`. So this compiles only because the check uses what the
    # destination declared.
    #
    # Only the positive case can be tested here: a destination that declares an
    # action it does not have fails its own resource verifier
    # (`AshQuick.LookupVerifierTest`).
    assert %Options{} = options!(PointsAtOtherName)
  end

  test "a field rendered by a widget is not asked for a lookup action" do
    # `Searchable`'s `:unlisted` belongs_to is the picker the first test in this
    # file refuses the page for. With a widget configured for it there is no
    # picker: `FormView.field_input/1` matches the widget clause first, so the
    # destination is never read and needs no lookup action.
    assert %Options{} =
             options!(Searchable, form: [widgets: %{unlisted: fn assigns -> assigns end}])
  end

  test "a dropdown destination carrying no extension is named with what points at it" do
    # Resolving the destination's action raises for a resource without the
    # extension, so the extension is checked first. Otherwise the error would
    # name only the destination and not the picker that led there.
    message =
      Exception.message(assert_raise(ArgumentError, fn -> options!(PointsAtNoExtension) end))

    assert message =~ "renders a dropdown onto"
    assert message =~ "NoExtension"
    assert message =~ "does not carry the AshQuick extension"

    # The fix is the extension, not a read action. Checked on the prose and not
    # on `read :index do`: with no extension there is no declaration to name, so
    # the generic clause would print `read nil do` and a refute on `read :index
    # do` would pass with the wrong message.
    assert message =~ "extensions: [AshQuick"
    refute message =~ "A lookup action has to exist"
  end

  test "the list action defaults to the resource's declaration, not to :index" do
    # The action name is read from the resource. So a resource whose searchable
    # read has another name can be listed without each QuickView repeating the
    # name.
    assert options!(OtherName).list_default_action == :search_them
  end

  describe "dropdowns placed outside a QuickView" do
    test "are held to the contract at the open, naming the relationship" do
      # No QuickView is involved: this is a picker that a custom LiveView or a
      # layout renders by hand. The check cannot run at compile time, so it runs
      # on the read the component was about to build, with the relationship and
      # the fix in the message.
      relationship = Ash.Resource.Info.relationship(Searchable, :unlisted)

      message =
        Exception.message(
          assert_raise(ArgumentError, fn -> Utils.lookup_action!(relationship) end)
        )

      # The message names the picker, not only the destination. Asserted whole,
      # because the relationship is interpolated and a stray `inspect/1` would
      # print `Searchable.:unlisted`.
      assert message =~ "A dropdown onto AshQuick.Test.Lookup.Searchable.unlisted searches"
      assert message =~ "defines no :index action"
    end

    test "resolve the destination's declaration when it satisfies the contract" do
      # The happy path is the one every dropdown in the app takes. It returns
      # the destination's declared action, not a literal `:index`.
      relationship = Ash.Resource.Info.relationship(PointsAtOtherName, :target)

      assert Utils.lookup_action!(relationship) == :search_them
    end
  end
end
