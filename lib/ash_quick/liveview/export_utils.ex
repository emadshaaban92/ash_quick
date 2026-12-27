defmodule AshQuick.LiveView.ExportUtils do
  @moduledoc false
  alias AshQuick.Labels
  alias NimbleCSV.RFC4180, as: CSV
  alias AshQuick.LiveView.QuickView.Options
  alias AshQuick.LiveView.EmbedValue

  alias AshQuick.LiveView.Utils

  @formula_triggers ["=", "+", "-", "@", "\t", "\r"]

  @doc """
  Writes the rows `query` reads to a file in `format`, stores it under
  `exports/<actor id>/` and answers `{:ok, download_url}`.

  Answers `{:error, {:too_many_rows, max}}`, having written nothing, when the
  query reads more rows than `AshQuick.Config.export_max_rows/0` allows.
  """
  def generate_export_url(query, actor, %Options{} = options, format, timezone)
      when format in [:xlsx, :csv] do
    case over_ceiling(query) do
      nil -> write_export(query, actor, options, format, timezone)
      max -> {:error, {:too_many_rows, max}}
    end
  end

  # Counts first, so a table too large to export is refused before any row is
  # read.
  defp over_ceiling(query) do
    case AshQuick.Config.export_max_rows() do
      :infinity -> nil
      max -> if Ash.count!(query) > max, do: max
    end
  end

  @doc """
  A text cell as a spreadsheet reads as text.

  Opened from a CSV, a cell starting with `=`, `+`, `-`, `@`, a tab or a
  carriage return is run as a formula, so a record named `=HYPERLINK(...)`
  would be live in the export of whoever opened it. Such a cell is written
  behind a `'`, which a spreadsheet takes as "this is text". A cell that is
  wholly a number is left alone: `-5` is a value, not a formula.
  """
  def neutralize(<<first::binary-size(1), _rest::binary>> = text)
      when first in @formula_triggers do
    case Float.parse(text) do
      {_number, ""} -> text
      _not_a_number -> "'" <> text
    end
  end

  def neutralize(text), do: text

  # sobelow_skip ["Traversal.FileModule"]
  defp write_export(query, actor, %Options{} = options, :xlsx, timezone) do
    # An xlsx string cell is never evaluated as a formula, so text is written as
    # it is.
    {header, body} = generate_stream_data(query, options, %{timezone: timezone, text: & &1})

    resource_name = Ash.Resource.Info.plural_name(options.resource)

    xlsx_stream =
      Exceed.Workbook.new("Export")
      |> Exceed.Workbook.add_worksheet(Exceed.Worksheet.new(resource_name, header, body))
      |> Exceed.stream!()

    {:ok, xlsx_tmp_file_name} = Briefly.create(extname: ".xlsx")

    xlsx_stream
    |> Stream.into(File.stream!(xlsx_tmp_file_name, [:write]))
    |> Stream.run()

    date_part =
      AshQuick.Config.now_in_timezone(timezone)
      |> Calendar.strftime("%y-%m-%d-%H-%M-%S")

    filename = "#{resource_name}-#{date_part}.xlsx"
    key = "exports/#{actor.id}/#{filename}"

    :ok =
      AshQuick.Storage.put_file(key, xlsx_tmp_file_name,
        content_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      )

    {:ok, AshQuick.Storage.download_url(key, filename: filename, expires_in: 3600)}
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp write_export(query, actor, %Options{} = options, :csv, timezone) do
    {header, body} =
      generate_stream_data(query, options, %{timezone: timezone, text: &neutralize/1})

    {:ok, csv_tmp_file_name} = Briefly.create(extname: ".csv")

    Stream.concat([header], body)
    |> CSV.dump_to_stream()
    |> Stream.into(File.stream!(csv_tmp_file_name, [:write, :utf8]))
    |> Stream.run()

    resource_name = Ash.Resource.Info.plural_name(options.resource)

    date_part =
      AshQuick.Config.now_in_timezone(timezone)
      |> Calendar.strftime("%y-%m-%d-%H-%M-%S")

    filename = "#{resource_name}-#{date_part}.csv"
    key = "exports/#{actor.id}/#{filename}"

    :ok = AshQuick.Storage.put_file(key, csv_tmp_file_name, content_type: "text/csv")

    {:ok, AshQuick.Storage.download_url(key, filename: filename, expires_in: 3600)}
  end

  defp generate_stream_data(query, options, ctx) do
    # Keyset paging when the action has it and the sort allows it, else offset.
    # Never a full read, which would hold the whole table in memory. Offset
    # batches can repeat or skip a row that changes meanwhile.
    #
    # Batches of up to 250 rows, limited by the action's `max_page_size`.
    paging = if keyset_sort?(query), do: :allow_stream_with, else: :stream_with

    rows = Ash.stream!(query, [{paging, :offset}, timeout: :infinity, batch_size: 250])

    header =
      options.export_fields
      |> Enum.map(&Labels.field/1)

    body =
      rows
      |> Stream.map(fn row ->
        options.export_fields
        |> Enum.map(&field_export_value(row, Utils.field_path(&1), ctx))
      end)

    {header, body}
  end

  # Without `config :ash, :keyset_signing_secret`, Ash raises on a keyset page
  # sorted by a type it cannot write as JSON, such as `Money`.
  defp keyset_sort?(%Ash.Query{} = query) do
    not is_nil(Application.get_env(:ash, :keyset_signing_secret)) or
      Enum.all?(query.sort, fn {field, _direction} ->
        case sort_type(field, query.resource) do
          nil -> false
          type -> Ash.Type.casts_from_untrusted_embedded?(type)
        end
      end)
  end

  defp sort_type(field, resource) when is_atom(field),
    do: resource |> Ash.Resource.Info.field(field) |> sort_type(resource)

  defp sort_type(%{type: type}, _resource) when not is_nil(type), do: type

  defp sort_type(%Ash.Resource.Aggregate{} = aggregate, resource) do
    case Ash.Resource.Info.aggregate_type(resource, aggregate) do
      {:ok, type} -> type
      _unknown -> nil
    end
  end

  defp sort_type(_field, _resource), do: nil

  defp field_export_value(nil, _path, _ctx) do
    ""
  end

  defp field_export_value(value, _path, _ctx) when is_number(value) do
    value
  end

  defp field_export_value(value, _path, ctx) when is_atom(value) do
    ctx.text.(Atom.to_string(value))
  end

  defp field_export_value(value, _path, ctx) when is_binary(value) do
    ctx.text.(value)
  end

  # One line, so the cell stays one row high.
  defp field_export_value(value, _path, ctx) when is_non_struct_map(value) do
    value |> AshQuick.LiveView.StoredMap.json() |> ctx.text.()
  end

  defp field_export_value(%DateTime{} = value, _path, ctx) do
    AshQuick.Config.format_datetime(value, ctx.timezone)
  end

  defp field_export_value(%Date{} = value, _path, _ctx) do
    AshQuick.Config.format_date(value)
  end

  defp field_export_value(%NaiveDateTime{} = value, _path, _ctx) do
    AshQuick.Config.format_datetime(value)
  end

  defp field_export_value(%Time{} = value, _path, ctx) do
    AshQuick.Config.format_time(value, format: :medium, timezone: ctx.timezone)
  end

  defp field_export_value(%{__struct__: Money} = value, _path, _ctx) do
    AshQuick.Config.format_money(value)
  end

  # The formula guard is applied once to the whole cell, not to each item.
  defp field_export_value(value, path, ctx) when is_list(value) do
    value
    |> Enum.map_join(", ", &field_export_value(&1, path, %{ctx | text: fn text -> text end}))
    |> ctx.text.()
  end

  defp field_export_value(value, [path], ctx) do
    field_export_value(value, path, ctx)
  end

  # A `sensitive?` field is masked in the file as on the page. Plain maps were
  # handled above, so only structs reach here.
  defp field_export_value(%resource{} = value, field_name, ctx) when is_atom(field_name) do
    case {AshQuick.Info.sensitive?(resource, field_name), Map.get(value, field_name)} do
      {true, nil} ->
        ""

      {true, field_value} ->
        AshQuick.Info.mask(field_value)

      {false, field_value} when is_list(field_value) ->
        list_export_value(resource, field_name, field_value, ctx)

      {false, field_value} ->
        if EmbedValue.embed?(field_value),
          do: embed_export_value(field_value, ctx),
          else: field_export_value(field_value, [], ctx)
    end
  end

  defp field_export_value(value, {relationship_name, rest}, ctx)
       when is_map(value) and is_atom(relationship_name) do
    field_export_value(Map.get(value, relationship_name), rest, ctx)
  end

  defp field_export_value(value, _path, ctx) do
    if String.Chars.impl_for(value) do
      ctx.text.(to_string(value))
    else
      ""
    end
  end

  # A list of stored maps or of embeds is written as a JSON list, `[{"a":1}]`.
  # Any other list is written as the page shows it.
  defp list_export_value(resource, field_name, value, ctx) do
    cond do
      EmbedValue.embed?(value) ->
        embed_export_value(value, ctx)

      AshQuick.LiveView.StoredMap.field?(Ash.Resource.Info.field(resource, field_name)) ->
        value |> AshQuick.LiveView.StoredMap.json() |> ctx.text.()

      true ->
        field_export_value(value, [], ctx)
    end
  end

  # An embed is written as the JSON of what the page shows of it, so a
  # `sensitive?` attribute inside it is masked in the file too.
  defp embed_export_value(value, ctx) do
    value |> EmbedValue.plain() |> AshQuick.LiveView.StoredMap.json() |> ctx.text.()
  end
end
