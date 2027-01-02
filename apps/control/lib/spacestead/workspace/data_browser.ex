defmodule Spacestead.Workspace.DataBrowser do
  @moduledoc """
  Read-only row browser for a per-app SQLite database (Data tab).

  The database is opened `mode: :readonly`; table names are validated
  against the actual table list before being quoted into SQL, and
  limit/offset are bound parameters. Cell values are stringified and
  capped so a huge blob/text cell cannot blow up the page.
  """

  alias Spacestead.Runtime.Paths

  @max_limit 100
  @default_limit 25
  @max_cell_chars 200

  def max_limit, do: @max_limit
  def default_limit, do: @default_limit

  @doc "Tables with row counts (same source as Runtime.data_tables/1)."
  def tables(app), do: Spacestead.Runtime.data_tables(app)

  @doc """
  One page of rows: `{:ok, %{table, columns, rows, total, limit, offset}}`
  or `{:error, :no_database | :unknown_table}`. Rows are lists of
  display strings aligned with `columns`.
  """
  def rows(app, table, limit \\ @default_limit, offset \\ 0) do
    limit = clamp_limit(limit)
    offset = clamp_offset(offset)
    path = Paths.db_path(app.id)

    cond do
      not File.exists?(path) ->
        {:error, :no_database}

      table not in Enum.map(tables(app), & &1.name) ->
        {:error, :unknown_table}

      true ->
        read_rows(path, table, limit, offset)
    end
  end

  defp read_rows(path, table, limit, offset) do
    quoted = ~s|"#{String.replace(table, "\"", "\"\"")}"|

    with {:ok, db} <- Exqlite.Sqlite3.open(path, mode: :readonly) do
      try do
        columns = columns(db, quoted)
        total = count(db, quoted)

        rows =
          with {:ok, stmt} <-
                 Exqlite.Sqlite3.prepare(
                   db,
                   "SELECT * FROM #{quoted} LIMIT ? OFFSET ?"
                 ),
               :ok <- Exqlite.Sqlite3.bind(stmt, [limit, offset]),
               {:ok, raw} <- Exqlite.Sqlite3.fetch_all(db, stmt) do
            Enum.map(raw, fn row -> Enum.map(row, &display/1) end)
          else
            _ -> []
          end

        {:ok,
         %{
           table: table,
           columns: columns,
           rows: rows,
           total: total,
           limit: limit,
           offset: offset
         }}
      after
        Exqlite.Sqlite3.close(db)
      end
    else
      _ -> {:error, :no_database}
    end
  rescue
    _ -> {:error, :no_database}
  end

  defp columns(db, quoted) do
    with {:ok, stmt} <- Exqlite.Sqlite3.prepare(db, "PRAGMA table_info(#{quoted})"),
         {:ok, rows} <- Exqlite.Sqlite3.fetch_all(db, stmt) do
      # PRAGMA table_info rows: cid, name, type, notnull, dflt_value, pk
      Enum.map(rows, fn row -> Enum.at(row, 1) end)
    else
      _ -> []
    end
  end

  defp count(db, quoted) do
    with {:ok, stmt} <- Exqlite.Sqlite3.prepare(db, "SELECT COUNT(*) FROM #{quoted}"),
         {:ok, [[n]]} <- Exqlite.Sqlite3.fetch_all(db, stmt) do
      n
    else
      _ -> 0
    end
  end

  @doc "Display string for one cell, capped at #{@max_cell_chars} chars."
  def display(nil), do: "NULL"
  def display(value) when is_integer(value) or is_float(value), do: to_string(value)

  def display(value) when is_binary(value) do
    text =
      if String.valid?(value) and String.printable?(value) do
        value
      else
        "<blob #{byte_size(value)} bytes>"
      end

    if String.length(text) > @max_cell_chars do
      String.slice(text, 0, @max_cell_chars) <> "… (truncated, #{String.length(text)} chars)"
    else
      text
    end
  end

  def display(value), do: value |> inspect() |> display()

  defp clamp_limit(limit) when is_integer(limit),
    do: limit |> max(1) |> min(@max_limit)

  defp clamp_limit(limit) when is_binary(limit) do
    case Integer.parse(limit) do
      {n, _} -> clamp_limit(n)
      :error -> @default_limit
    end
  end

  defp clamp_limit(_), do: @default_limit

  defp clamp_offset(offset) when is_integer(offset), do: max(offset, 0)

  defp clamp_offset(offset) when is_binary(offset) do
    case Integer.parse(offset) do
      {n, _} -> clamp_offset(n)
      :error -> 0
    end
  end

  defp clamp_offset(_), do: 0
end
