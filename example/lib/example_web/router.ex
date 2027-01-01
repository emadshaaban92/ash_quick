defmodule ExampleWeb.Router do
  use ExampleWeb, :router

  # For `quick_view/3`. The macro writes each view's base path into the route
  # metadata, where the view reads it at request time.
  import AshQuick.LiveView.Router
  import ExampleWeb.UserAuth

  # First mount stage in the test build, so a browser test's LiveView reads
  # inside the test's database transaction. See `ExampleWeb.SqlSandbox`.
  @sandbox if Application.compile_env(:example, :sql_sandbox),
             do: [ExampleWeb.SqlSandbox],
             else: []

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {ExampleWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_user
    plug :assign_scope
  end

  pipeline :user_required do
    plug :require_user
  end

  scope "/", ExampleWeb do
    pipe_through :browser

    # No token resolves without a session, but AshQuick's mount still runs here
    # to read the address. `:assign_scope` builds the same scope on both sides
    # of the sign-in page.
    live_session :no_user,
      layout: {ExampleWeb.Layouts, :app},
      on_mount:
        @sandbox ++
          [
            {ExampleWeb.UserAuth, :assign_current_user},
            AshQuick.LiveView.Mount,
            {ExampleWeb.UserAuth, :assign_scope},
            {ExampleWeb.UserAuth, :require_no_user}
          ] do
      live "/login", LoginLive, :index
    end

    post "/session", SessionController, :create
    get "/sign-out", SessionController, :delete
  end

  scope "/", ExampleWeb do
    pipe_through [:browser, :user_required]

    # AshQuick's mount goes first: it resolves the tab's impersonation and reads
    # the connection's address, and `:assign_scope` uses both.
    live_session :authenticated,
      layout: {ExampleWeb.Layouts, :app},
      on_mount:
        @sandbox ++
          [
            {ExampleWeb.UserAuth, :assign_current_user},
            AshQuick.LiveView.Mount,
            {ExampleWeb.UserAuth, :assign_scope},
            {ExampleWeb.UserAuth, :require_user},
            AshQuick.LiveView.RouteGate
          ] do
      live "/", HomeLive, :index

      quick_view "/stores", StoreLive.Quick
      quick_view "/brands", BrandLive.Quick
      quick_view "/categories", CategoryLive.Quick
      quick_view "/products", ProductLive.Quick

      # Only `Product.reprice` writes these, so there is no create form.
      quick_view "/price_changes", PriceChangeLive.Quick, except: [:create]

      quick_view "/users", UserLive.Quick

      # Append-only, and read-only to a person.
      quick_view "/audit_logs", AuditLogLive.Quick, only: [:index, :show]
      quick_view "/file_objects", FileObjectLive.Quick, only: [:index, :show]

      # AshQuick's own page over `AshQuick.BrowserSessionPresence`. It needs its
      # own scope, because the outer one prefixes `ExampleWeb.` to every module.
      scope "/", alias: false do
        live "/browser_sessions", AshQuick.LiveView.BrowserSessionsLive, :index
      end
    end
  end

  # Pages over resources that only exist in the test build (`test/support`).
  # They are behind the same session and sign-in as every other page. No role is
  # granted them, so they skip the access gate, and no nav or grid offers them.
  if Application.compile_env(:example, :test_routes) do
    # Where `AshQuick.Storage.Local` and `AshQuick.Storage.S3.Proxy` serve their
    # objects, for the tests that swap `:storage` (`config/test.exs` sets
    # `:at`). Outside every pipeline: a link's token opens a private object, not
    # the session.
    scope "/test", alias: false do
      forward "/files", AshQuick.Storage.Local.Plug
      forward "/proxied_files", AshQuick.Storage.S3.Proxy.Plug
    end

    # The picker alone, under a policy that allows no inline script or style.
    # Its page reads no record, so it needs no sign-in.
    scope "/test", alias: false do
      pipe_through [:browser, ExampleWeb.StrictCsp]

      live_session :test_picker, on_mount: @sandbox do
        live "/picker", Example.Test.PickerLive
      end
    end

    scope "/test", alias: false do
      pipe_through [:browser, :user_required]

      live_session :test_only,
        layout: {ExampleWeb.Layouts, :app},
        on_mount:
          @sandbox ++
            [
              {ExampleWeb.UserAuth, :assign_current_user},
              AshQuick.LiveView.Mount,
              {ExampleWeb.UserAuth, :assign_scope}
            ] do
        quick_view "/actor_rows", Example.Test.ActorRowsLive.Quick
        quick_view "/atomic_brands", Example.Test.AtomicBrandLive.Quick
        quick_view "/brand_filter", Example.Test.BrandFilterLive.Quick
        quick_view "/brand_record_filter", Example.Test.BrandRecordFilterLive.Quick
        quick_view "/bulk_guarded", Example.Test.BulkGuardedLive.Quick
        quick_view "/bulk_inputs", Example.Test.BulkInputsLive.Quick
        quick_view "/bulk_named", Example.Test.BulkNamedLive.Quick
        quick_view "/checkbox_widths", Example.Test.CheckboxWidthsLive.Quick
        quick_view "/counted_bins", Example.Test.CountedBinsLive.Quick
        quick_view "/counted_box_codes", Example.Test.CountedBoxCodesLive.Quick
        quick_view "/counted_boxes", Example.Test.CountedBoxesLive.Quick
        quick_view "/created_picks", Example.Test.CreatedPicksLive.Quick
        quick_view "/dated_entries", Example.Test.DatedEntriesLive.Quick
        quick_view "/default_pages", Example.Test.DefaultPagesLive.Quick
        quick_view "/digits_only", Example.Test.DigitsOnlyLive.Quick
        quick_view "/downloadable", Example.Test.DownloadableLive.Quick
        quick_view "/embed_pages", Example.Test.EmbedPagesLive.Quick
        quick_view "/enum_picks", Example.Test.EnumPicksLive.Quick
        quick_view "/field_rows", Example.Test.FieldRowsLive.Quick
        quick_view "/filter_fields", Example.Test.FilterFieldsLive.Quick
        quick_view "/filter_fields_cells", Example.Test.FilterFieldsCellsLive.Quick
        quick_view "/filter_fields_named", Example.Test.FilterFieldsNamedLive.Quick
        quick_view "/filter_fields_none", Example.Test.FilterFieldsNoneLive.Quick
        quick_view "/filter_fields_salary", Example.Test.FilterFieldsSalaryLive.Quick
        quick_view "/filter_fields_drawn_none", Example.Test.FilterFieldsDrawnNoneLive.Quick
        quick_view "/filter_fields_drawn_named", Example.Test.FilterFieldsDrawnNamedLive.Quick
        quick_view "/saved_filters", Example.Test.SavedFiltersLive.Quick
        quick_view "/saved_filters_narrow", Example.Test.SavedFiltersNarrowLive.Quick
        quick_view "/form_inputs", Example.Test.FormInputsLive.Quick
        quick_view "/form_stages", Example.Test.FormStagesLive.Quick
        quick_view "/hidden_address", Example.Test.HiddenAddressLive.Quick
        quick_view "/hidden_fields", Example.Test.HiddenFieldsLive.Quick
        quick_view "/labelled_loans", Example.Test.LabelledLoansLive.Quick
        quick_view "/last_writes", Example.Test.LastWritesLive.Quick
        quick_view "/live_rows", Example.Test.LiveRowsLive.Quick
        quick_view "/long_forms", Example.Test.LongFormsLive.Quick
        quick_view "/managed_nest", Example.Test.ManagedNestLive.Quick
        quick_view "/keyed_rows", Example.Test.KeyedRowsLive.Quick
        quick_view "/keyed_items", Example.Test.KeyedItemsLive.Quick
        quick_view "/union_marks", Example.Test.UnionMarksLive.Quick
        quick_view "/required_union_marks", Example.Test.RequiredUnionMarksLive.Quick
        quick_view "/tagged_union_marks", Example.Test.TaggedUnionMarksLive.Quick
        quick_view "/managed_rows", Example.Test.ManagedRowsLive.Quick
        quick_view "/managed_rows_held", Example.Test.ManagedRowsHeldLive.Quick
        quick_view "/managed_rows_narrow", Example.Test.ManagedRowsNarrowLive.Quick
        quick_view "/managed_rows_locked", Example.Test.ManagedRowsLockedLive.Quick
        quick_view "/managed_rows_hidden", Example.Test.ManagedRowsHiddenLive.Quick
        quick_view "/lookup_items", Example.Test.LookupItemsLive.Quick
        quick_view "/named_rows", Example.Test.NamedRowsLive.Quick
        quick_view "/named_rows_counted", Example.Test.NamedRowsCountedLive.Quick
        quick_view "/custom_details", Example.Test.CustomDetailsLive.Quick
        quick_view "/neighbour_queue", Example.Test.NeighbourQueueLive.Quick
        quick_view "/neighbour_rows", Example.Test.NeighbourRowsLive.Quick
        quick_view "/nested_items", Example.Test.NestedItemsLive.Quick
        quick_view "/offset_pages", Example.Test.OffsetPagesLive.Quick
        quick_view "/opened_rows", Example.Test.OpenedRowsLive.Quick
        quick_view "/order_forms", Example.Test.OrderFormsLive.Quick
        quick_view "/opened_rows_primary", Example.Test.OpenedRowsLive.Primary
        quick_view "/picked_labels", Example.Test.PickedLabelsLive.Quick
        quick_view "/picked_rows", Example.Test.PickedRowsLive.Quick
        quick_view "/printable", Example.Test.PrintableLive.Quick
        quick_view "/record_filter", Example.Test.RecordFilterLive.Quick
        quick_view "/record_cell_filter", Example.Test.RecordCellFilterLive.Quick
        quick_view "/record_equals_filter", Example.Test.RecordEqualsFilterLive.Quick
        quick_view "/quiet_writes", Example.Test.QuietWritesLive.Quick
        quick_view "/private_create", Example.Test.PrivateCreateLive.Quick
        quick_view "/picked_places", Example.Test.PickedPlacesLive.Quick
        quick_view "/related_filter", Example.Test.RelatedFilterLive.Quick
        quick_view "/related_filter_default", Example.Test.RelatedFilterDefaultLive.Quick
        quick_view "/related_filter_defaults", Example.Test.RelatedFilterDefaultsLive.Quick
        quick_view "/required_attachments", Example.Test.RequiredAttachmentsLive.Quick
        quick_view "/required_entries", Example.Test.RequiredEntriesLive.Quick
        quick_view "/required_picks", Example.Test.RequiredPicksLive.Quick
        quick_view "/secrets", Example.Test.SecretsLive.Quick
        quick_view "/shadowed_arguments", Example.Test.ShadowedArgumentsLive.Quick
        quick_view "/shaped_bundles", Example.Test.ShapedBundlesLive.Quick
        quick_view "/shaped_orders", Example.Test.ShapedOrdersLive.Quick
        quick_view "/second_lists", Example.Test.SecondListsLive.Quick
        quick_view "/shelved_crates", Example.Test.ShelvedCratesLive.Quick
        quick_view "/small_pages", Example.Test.SmallPagesLive.Quick
        quick_view "/sorted_rows", Example.Test.SortedRowsLive.Quick
        quick_view "/sorted_rows_named", Example.Test.SortedRowsNamedLive.Quick
        quick_view "/sourced_labels", Example.Test.SourcedLabelsLive.Quick
        quick_view "/stored_map_lists", Example.Test.StoredMapListsLive.Quick
        quick_view "/two_file_rows", Example.Test.TwoFileRowsLive.Quick
        quick_view "/typed_inputs", Example.Test.TypedInputsLive.Quick
        quick_view "/uncounted_pages", Example.Test.UncountedPagesLive.Quick
        quick_view "/unseen_keepers", Example.Test.UnseenKeepersLive.Quick
        quick_view "/value_lists", Example.Test.ValueListsLive.Quick
        quick_view "/vault_filter", Example.Test.VaultFilterLive.Quick
        quick_view "/wide_offset_pages", Example.Test.WideOffsetPagesLive.Quick
        quick_view "/worded_policy", Example.Test.WordedPolicyLive.Quick
        quick_view "/writers_only", Example.Test.WritersOnlyLive.Quick
        live "/nested_gate", Example.Test.NestedGateLive
        live "/kept_filter", Example.Test.KeptFilterLive
        live "/filter_shelf", Example.Test.FilterShelfLive
      end
    end
  end

  if Application.compile_env(:example, :dev_routes) do
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: ExampleWeb.Telemetry
    end
  end
end
