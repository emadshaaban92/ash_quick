defmodule ExampleWeb.FormModelTest do
  @moduledoc """
  Random walks over forms with sub-forms, each checked against a model of
  what the save must store (`ExampleWeb.FormModel`). The model follows the
  rows as the person moves them: Add, ✕, typing, picking, and a reorder as a
  template's `_sort_` input posts it. Each page's own rules then say what a
  save keeps: a field the page hides or disables keeps its stored value, a
  list the page holds back keeps its rows, and a save the page cannot make
  stores nothing.

  A walk that ends with what the model does not expect shrinks to the
  fewest steps that still show it.
  """
  use ExampleWeb.FeatureCase, async: true
  import ExUnitProperties
  # PhoenixTest's `check` would clash with StreamData's `check all`.
  import PhoenixTest, only: []

  import ExUnit.CaptureLog
  import ExampleWeb.FormModel, only: [held: 3, require!: 1, value: 3]

  alias Example.Test.EmbedPages
  alias Example.Test.ManagedRows
  alias Example.Test.UnionMarks
  alias Example.Test.ShapedBundles
  alias ExampleWeb.FormModel
  alias ExampleWeb.FormWalk

  @runs String.to_integer(System.get_env("MODEL_RUNS", "25"))
  @steps 10

  # A crash of the view must reach `alive!/3` as an exit, not kill the test.
  setup %{conn: conn, admin: admin} do
    Process.flag(:trap_exit, true)
    {:ok, conn: log_in(conn, admin)}
  end

  describe "shaped bundles" do
    @shape %{
      lists: %{
        "items" => %{lists: %{"parts" => %{}}, singles: %{"spec" => %{}}}
      },
      singles: %{"shipping" => %{}}
    }
    @picks %{"kind" => ~w(good device service), "channel" => ~w(retail wholesale)}

    # No reorder on an update: a stored row with no primary key that a
    # `_sort_` moves on a change still saves the held values of the row that
    # stood at its new place. A known gap, not yet fixed.
    property "an update stores what the model says", %{conn: conn} do
      check all attrs <- bundle(), steps <- FormWalk.steps(@steps), max_runs: @runs do
        record = create(ShapedBundles, attrs)
        path = "/test/shaped_bundles/#{record.id}/update"

        walk(conn, path, {ShapedBundles, record.id, [], @shape}, steps, &bundle_saves/1,
          reorder: false,
          settle: &bundle_settle/1
        )
      end
    end

    property "a create stores what the model says", %{conn: conn} do
      check all steps <- FormWalk.steps(@steps), max_runs: @runs do
        walk(
          conn,
          "/test/shaped_bundles/create",
          {ShapedBundles, nil, [], @shape},
          steps,
          &bundle_saves/1,
          settle: &bundle_settle/1
        )
      end
    end
  end

  # `Example.Test.ShapedBundlesLive.Quick`'s rules: a field a row hides keeps
  # what the row stores, and so does a discount on a retail bundle, and the
  # whole shipping address on a wholesale one.
  defp bundle_saves(root) do
    code = value(root, ShapedBundles, :code)
    require!(code != nil)
    channel = value(root, ShapedBundles, :channel)
    wholesale? = channel == :wholesale

    shipping =
      if wholesale?,
        do: held(root, ShapedBundles, :shipping),
        else: address(root.singles["shipping"])

    %{
      code: code,
      channel: channel,
      shipping: shipping,
      items: Enum.map(root.lists["items"], &item(&1, wholesale?))
    }
  end

  # A field or sub-form the page holds back is drawn again as it is stored:
  # what was typed into it is gone.
  defp bundle_settle(root) do
    wholesale? = value(root, ShapedBundles, :channel) == :wholesale

    root
    |> update_in(
      [:singles, "shipping"],
      &if(wholesale?, do: FormModel.reset(&1), else: settle_address(&1))
    )
    |> update_in([:lists, "items"], fn items -> Enum.map(items, &settle_item(&1, wholesale?)) end)
  end

  defp settle_address(nil), do: nil

  defp settle_address(node) do
    if value(node, ShapedBundles.Address, :country) == "US",
      do: node,
      else: FormModel.drop_typed(node, ["region"])
  end

  defp settle_item(node, wholesale?) do
    kind = value(node, ShapedBundles.Item, :kind)
    device? = kind == :device

    held =
      Enum.reject(
        [{"serial", device?}, {"hours", kind == :service}, {"discount", wholesale?}],
        &elem(&1, 1)
      )

    node = FormModel.drop_typed(node, Enum.map(held, &elem(&1, 0)))

    if device? do
      node
    else
      stored = FormModel.reset(node)
      %{node | lists: stored.lists, singles: stored.singles}
    end
  end

  defp address(nil), do: nil

  defp address(node) do
    address = ShapedBundles.Address
    country = value(node, address, :country)
    us? = country == "US"
    region = if us?, do: value(node, address, :region), else: held(node, address, :region)

    if is_nil(country) and is_nil(region),
      do: nil,
      else: %{country: country, region: region}
  end

  defp item(node, wholesale?) do
    item = ShapedBundles.Item
    kind = value(node, item, :kind)
    shown = &if(&1, do: value(node, item, &2), else: held(node, item, &2))

    # A device's serial is only drawn required: the resource takes a blank
    # one. A device that keeps hours is refused by the resource.
    hours = shown.(kind == :service, :hours)
    require!(kind != :device or hours == nil)

    %{
      kind: kind,
      serial: shown.(kind == :device, :serial),
      hours: hours,
      discount: shown.(wholesale?, :discount),
      parts:
        if(kind == :device,
          do: Enum.map(node.lists["parts"], &%{name: value(&1, ShapedBundles.Part, :name)}),
          else: held(node, item, :parts)
        ),
      spec: if(kind == :device, do: spec(node.singles["spec"]), else: held(node, item, :spec))
    }
  end

  defp spec(nil), do: nil
  # Unlike the bundle's own address, a row's stored spec cleared is kept,
  # empty.
  defp spec(node) do
    case value(node, ShapedBundles.Spec, :watts) do
      nil when is_nil(node.origin) -> nil
      watts -> %{watts: watts}
    end
  end

  defp bundle do
    gen all(
          channel <- StreamData.member_of([:retail, :wholesale]),
          items <- StreamData.list_of(bundle_item(), max_length: 3),
          shipping <- StreamData.one_of([StreamData.constant(nil), address_attrs()])
        ) do
      %{channel: channel, items: items, shipping: shipping}
    end
  end

  defp bundle_item do
    discount = StreamData.one_of([StreamData.constant(nil), StreamData.integer(1..9)])

    StreamData.one_of([
      StreamData.fixed_map(%{kind: StreamData.constant(:good), discount: discount}),
      StreamData.fixed_map(%{
        kind: StreamData.constant(:device),
        serial: StreamData.map(StreamData.integer(1..9), &"SN-S#{&1}"),
        discount: discount,
        parts:
          StreamData.list_of(
            StreamData.fixed_map(%{name: StreamData.member_of(~w(pa pb pc))}),
            max_length: 2
          ),
        spec:
          StreamData.one_of([
            StreamData.constant(nil),
            StreamData.fixed_map(%{watts: StreamData.integer(1..9)})
          ])
      }),
      StreamData.fixed_map(%{
        kind: StreamData.constant(:service),
        hours: StreamData.integer(1..9),
        discount: discount
      })
    ])
  end

  defp address_attrs do
    StreamData.fixed_map(%{
      country: StreamData.member_of(["US", "EG"]),
      region: StreamData.member_of([nil, "CA"])
    })
  end

  describe "managed rows" do
    @rows_shape %{lists: %{"items" => %{}}}

    # The plain page, a page that disables each row's note, and pages that
    # disable or hide the whole list on an update.
    for page <- ~w(managed_rows managed_rows_held managed_rows_locked managed_rows_hidden) do
      @page page
      property "an update on #{page} stores what the model says", %{conn: conn} do
        check all attrs <- managed(), steps <- FormWalk.steps(@steps), max_runs: @runs do
          record = create(ManagedRows, attrs)
          path = "/test/#{@page}/#{record.id}/update"

          walk(
            conn,
            path,
            {ManagedRows, record.id, [:items], @rows_shape},
            steps,
            &rows_saves(&1, @page),
            unordered: [:items]
          )
        end
      end
    end
  end

  # Each page's rule: `managed_rows_held` keeps each row's stored note, and
  # `managed_rows_locked` and `managed_rows_hidden` keep the stored rows as
  # they are. Otherwise a row keeps what was typed, else what it stores, its
  # unreadable secret included.
  defp rows_saves(root, page) do
    item = ManagedRows.Item
    code = value(root, ManagedRows, :code)
    require!(code != nil)

    items =
      if page in ~w(managed_rows_locked managed_rows_hidden) do
        Enum.map(held(root, ManagedRows, :items), &Map.take(&1, [:status, :note, :secret]))
      else
        Enum.map(root.lists["items"], fn node ->
          %{
            status: value(node, item, :status),
            note:
              if(page == "managed_rows_held",
                do: held(node, item, :note),
                else: value(node, item, :note)
              ),
            secret: value(node, item, :secret)
          }
        end)
      end

    %{code: code, items: items}
  end

  defp managed do
    row =
      StreamData.fixed_map(%{
        status: StreamData.member_of(["a", "b", "c"]),
        note: StreamData.member_of([nil, "kept"]),
        secret: StreamData.member_of([nil, "first", "second"])
      })

    gen(all(items <- StreamData.list_of(row, max_length: 3), do: %{items: items}))
  end

  describe "embed pages" do
    @embeds_shape %{
      lists: %{"lines" => %{singles: %{"maker" => %{}}}, "seats" => %{}},
      singles: %{"contact" => %{}}
    }

    # No reorder, for the same gap as a bundle's rows: a line has no key.
    property "an update stores what the model says", %{conn: conn} do
      check all attrs <- embeds(), steps <- FormWalk.steps(@steps), max_runs: @runs do
        record = create(EmbedPages, Map.delete(attrs, :tags))
        tag(record, attrs.tags)
        path = "/test/embed_pages/#{record.id}/update"

        walk(conn, path, {EmbedPages, record.id, [:tags], @embeds_shape}, steps, &embeds_saves/1,
          reorder: false
        )
      end
    end
  end

  # `Example.Test.EmbedPagesLive.Quick` draws the embeds read-only on a sealed
  # record. A secret left blank keeps what it stores, and a field no reader
  # sees keeps its stored value or default. The walk picks no tag.
  #
  # A single embed whose inputs are all left blank is saved as none, an
  # unseen field with it. A secret's input is drawn blank, and a blank
  # secret posts the one stored.
  defp embeds_saves(root) do
    code = value(root, EmbedPages, :code)
    require!(code != nil)
    sealed? = held(root, EmbedPages, :sealed)
    kept = &held(root, EmbedPages, &1)

    %{
      code: code,
      sealed: sealed?,
      contact: if(sealed?, do: kept.(:contact), else: contact(root.singles["contact"])),
      lines: if(sealed?, do: kept.(:lines), else: Enum.map(root.lists["lines"], &line/1)),
      seats: if(sealed?, do: kept.(:seats), else: Enum.map(root.lists["seats"], &seat/1)),
      tags: Enum.map(kept.(:tags), &%{name: &1.name})
    }
  end

  defp contact(nil), do: nil

  defp contact(node) do
    contact = EmbedPages.Contact
    name = value(node, contact, :name)
    pin = secret(node, contact, :pin)
    born_on = value(node, contact, :born_on)

    if is_nil(name) and is_nil(born_on) and is_nil(pin),
      do: nil,
      else: %{name: name, pin: pin, born_on: born_on, note: held(node, contact, :note)}
  end

  defp line(node) do
    line = EmbedPages.Line

    %{
      name: value(node, line, :name),
      pin: secret(node, line, :pin),
      maker: maker(node.singles["maker"])
    }
  end

  defp maker(nil), do: nil

  defp maker(node) do
    maker = EmbedPages.Maker
    name = value(node, maker, :name)
    token = secret(node, maker, :token)

    # As a bundle row's spec: a row's stored maker cleared is kept, empty.
    if is_nil(node.origin) and is_nil(name) and is_nil(token),
      do: nil,
      else: %{name: name, token: token}
  end

  defp seat(node) do
    seat = EmbedPages.Seat
    %{name: value(node, seat, :name), pin: secret(node, seat, :pin)}
  end

  defp secret(node, resource, field) do
    case node.typed[to_string(field)] do
      "" -> held(node, resource, field)
      _ -> value(node, resource, field)
    end
  end

  defp embeds do
    pin = StreamData.member_of([nil, "pin-zq-one", "pin-zq-two"])
    name = StreamData.member_of(["First", "Second"])

    gen all(
          sealed <- StreamData.boolean(),
          contact <-
            StreamData.one_of([
              StreamData.constant(nil),
              StreamData.fixed_map(%{name: name, pin: pin})
            ]),
          lines <-
            StreamData.list_of(
              StreamData.fixed_map(%{
                name: name,
                pin: pin,
                maker:
                  StreamData.one_of([
                    StreamData.constant(nil),
                    StreamData.fixed_map(%{name: name, token: pin})
                  ])
              }),
              max_length: 2
            ),
          seats <-
            StreamData.list_of(StreamData.fixed_map(%{name: name, pin: pin}), max_length: 2),
          tags <- StreamData.integer(0..2)
        ) do
      %{sealed: sealed, contact: contact, lines: lines, seats: seats, tags: tags}
    end
  end

  defp tag(record, count) do
    for _ <- 1..count//1 do
      tag = Ash.create!(EmbedPages.Tag, %{name: unique("T")}, authorize?: false)
      Ash.create!(EmbedPages.Tagging, %{record_id: record.id, tag_id: tag.id}, authorize?: false)
    end
  end

  describe "union marks" do
    @marks_shape %{
      lists: %{"marks" => %{}},
      singles: %{"mark" => %{}, "word_mark" => %{}, "card" => %{}}
    }
    @card_picks %{"kind" => ~w(a b)}

    # No reorder, for the same gap as a bundle's rows: a union row has no key.
    property "an update stores what the model says", %{conn: conn} do
      check all attrs <- union_marks(), steps <- FormWalk.steps(@steps), max_runs: @runs do
        record = create(UnionMarks, attrs)
        path = "/test/union_marks/#{record.id}/update"

        walk(conn, path, {UnionMarks, record.id, [], @marks_shape}, steps, &marks_saves/1,
          reorder: false,
          picks: @card_picks
        )
      end
    end

    property "a create stores what the model says", %{conn: conn} do
      check all steps <- FormWalk.steps(@steps), max_runs: @runs do
        walk(
          conn,
          "/test/union_marks/create",
          {UnionMarks, nil, [], @marks_shape},
          steps,
          &marks_saves/1,
          picks: @card_picks
        )
      end
    end
  end

  # A new union sub-form is drawn as its first member. Left empty, a new
  # single one saves none; a stored one posts its member's name, so it is
  # never blank.
  defp marks_saves(root) do
    code = value(root, UnionMarks, :code)
    require!(code != nil)

    %{
      code: code,
      mark: single(root.singles["mark"], :tag),
      word_mark: single(root.singles["word_mark"], :word),
      card: single(root.singles["card"], :a),
      marks: marks(root)
    }
  end

  # A create whose list no row was ever added to stores no list.
  defp marks(%{origin: nil, lists: %{"marks" => []}, touched: []}), do: nil
  defp marks(root), do: Enum.map(root.lists["marks"], &member(&1, :tag))

  defp single(nil, _first), do: nil

  defp single(node, first) do
    {type, value} = member(node, first)
    blank? = value |> plain_member() |> Enum.all?(&is_nil/1)
    if is_nil(node.origin) and blank?, do: nil, else: {type, value}
  end

  defp plain_member(%{kind: _} = card), do: [card.text]
  defp plain_member(%{} = tag), do: Map.values(tag)
  defp plain_member(word), do: [word]

  # A card's kind is its union's tag: a picked kind picks the member. The
  # page posts the text still drawn when the member changes, so it is kept.
  defp member(node, first) do
    case Map.get(node, :union, first) do
      :tag -> {:tag, %{text: value(node, UnionMarks.Tag, :text)}}
      :word -> {:word, word(node)}
      card -> card(node, card)
    end
  end

  defp card(node, member) do
    kind =
      if Map.has_key?(node.typed, "kind"), do: value(node, UnionMarks.Card, :kind), else: member

    {kind, %{kind: kind, text: value(node, UnionMarks.Card, :text)}}
  end

  defp word(node) do
    case Map.fetch(node.typed, "value") do
      {:ok, ""} -> nil
      {:ok, text} -> text
      :error -> node.origin && node.origin.value
    end
  end

  defp union_marks do
    tag =
      StreamData.map(
        StreamData.member_of(["a", "b"]),
        &%Ash.Union{type: :tag, value: %{text: &1}}
      )

    word = StreamData.map(StreamData.member_of(["w", "v"]), &%Ash.Union{type: :word, value: &1})
    none = StreamData.constant(nil)

    card =
      StreamData.map(
        StreamData.tuple({StreamData.member_of([:a, :b]), StreamData.member_of(["c", "d"])}),
        fn {kind, text} -> %Ash.Union{type: kind, value: %{kind: kind, text: text}} end
      )

    StreamData.fixed_map(%{
      mark: StreamData.one_of([none, tag, word]),
      word_mark: StreamData.one_of([none, word, tag]),
      card: StreamData.one_of([none, card]),
      marks: StreamData.list_of(StreamData.one_of([tag, word]), max_length: 2)
    })
  end

  defp create(resource, attrs) do
    resource
    |> Ash.Changeset.for_create(:create, Map.put(attrs, :code, unique("M-")))
    |> Ash.create!(authorize?: false)
  end

  defp stored(_resource, nil, _loads), do: nil

  defp stored(resource, id, loads) do
    case Ash.get(resource, id, authorize?: false, load: loads) do
      {:ok, record} -> FormModel.plain(record)
      _ -> nil
    end
  end

  # Walks the page at `path` with `steps`, saves, and checks the save against
  # what `saves` answers for the model. A create types a code of its own
  # first, so its record can be found, and the walk never types over it.
  defp walk(conn, path, {resource, id, loads, shape}, steps, saves, opts \\ []) do
    {:ok, view, _html} = live(conn, path)
    before = stored(resource, id, loads)
    root = FormModel.node(before, shape)
    code = unique("W-")

    root =
      if id do
        root
      else
        FormWalk.run(view, {:type, {"form[code]", code}})
        FormModel.apply(root, {:type, {"form[code]", code}})
      end

    settle = Keyword.get(opts, :settle, & &1)

    walk_opts = [
      picks: Keyword.get(opts, :picks, @picks),
      sort: Keyword.get(opts, :reorder, true),
      skip: ["form[code]"]
    ]

    {root, history} =
      Enum.reduce(steps, {root, []}, fn drawn, {root, history} ->
        case alive!(path, history, fn -> FormWalk.step(view, drawn, walk_opts) end) do
          nil -> {root, history}
          step -> {root |> FormModel.apply(step) |> settle.(), history ++ [step]}
        end
      end)

    assert_size_kept(conn, path, view, history)

    alive!(path, history, fn ->
      capture_log(fn -> view |> form(FormWalk.form()) |> render_submit() end)
    end)

    id = id || created_id(resource, code)
    after_save = stored(resource, id, loads)
    sorted = Keyword.get(opts, :unordered, [])

    case FormModel.expect(fn -> saves.(root) end) do
      {:ok, expected} ->
        expected = sort(expected, sorted)
        got = after_save && sort(FormModel.project(expected, after_save), sorted)

        assert got == expected, """
        #{path} after #{inspect(history)}
          expected #{inspect(expected)}
          stored   #{inspect(got)}
        """

      :refused ->
        assert after_save == before, """
        #{path} after #{inspect(history)} should store nothing
          before #{inspect(before)}
          stored #{inspect(after_save)}
        """
    end
  end

  # A form is as big as what it holds, however many changes made it: a fresh
  # view sent the same params once is the yardstick.
  defp assert_size_kept(conn, path, view, history) do
    {:ok, fresh, _html} = live(conn, path)
    params = %{"form" => FormWalk.page_params(view), "_target" => ["form"]}
    capture_log(fn -> render_change(fresh, "validate", params) end)
    walked = size(view)
    yardstick = size(fresh)

    assert walked < yardstick * 4, """
    #{path} grew to #{walked} words after #{inspect(history)}; a fresh view holds #{yardstick}
    """
  end

  defp size(view), do: view.pid |> :sys.get_state() |> :erts_debug.flat_size()

  # A view that crashes takes the test down with it, before the walk can say
  # which steps did it.
  defp alive!(path, history, fun) do
    fun.()
  catch
    :exit, reason ->
      flunk(
        "#{path} crashed after #{inspect(history)} and one more step:\n#{inspect(reason, limit: 5)}"
      )
  end

  defp created_id(resource, code) do
    resource
    |> Ash.read!(authorize?: false)
    |> Enum.find_value(&(&1.code == code && &1.id))
  end

  defp sort(map, keys),
    do: Enum.reduce(keys, map, fn key, map -> Map.update!(map, key, &Enum.sort/1) end)
end
