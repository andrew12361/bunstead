defmodule Spacestead.BootBackup do
  @moduledoc """
  Synchronous boot child placed before Ecto.Migrator in releases.

  Copies the existing control database with SQLite VACUUM INTO (a consistent
  snapshot including WAL contents) to <db-dir>/backups, keeping the newest
  five. No-op outside releases or when there is no existing database file.
  """
  use GenServer
  require Logger

  @keep 5

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    if Application.get_env(:spacestead, :boot_backup, false), do: backup!()
    {:ok, %{}}
  end

  def backup! do
    config = Spacestead.Repo.config()
    database = Keyword.get(config, :database)

    if is_binary(database) and File.exists?(database) and File.stat!(database).size > 0 do
      dir = Path.join(Path.dirname(database), "backups")
      File.mkdir_p!(dir)
      stamp = Calendar.strftime(DateTime.utc_now(), "%Y%m%dT%H%M%S")
      target = Path.join(dir, "spacestead-#{stamp}-#{System.unique_integer([:positive])}.db")
      Spacestead.Repo.query!("VACUUM INTO ?", [target])
      prune(dir)
      Logger.info("control database backup written to #{target}")
      {:ok, target}
    else
      :noop
    end
  end

  defp prune(dir) do
    dir
    |> File.ls!()
    |> Enum.filter(&(String.ends_with?(&1, ".db") and not String.starts_with?(&1, "manual-")))
    |> Enum.sort(:desc)
    |> Enum.drop(@keep)
    |> Enum.each(&File.rm(Path.join(dir, &1)))
  end
end
