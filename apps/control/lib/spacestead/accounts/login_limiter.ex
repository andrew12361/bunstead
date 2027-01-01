defmodule Spacestead.Accounts.LoginLimiter do
  @moduledoc "Small in-memory per email+IP login limiter; account lockout is persisted separately."
  use GenServer

  @table __MODULE__
  @window_seconds 15 * 60
  @max_failures 10

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  def allowed?(key) do
    now = System.system_time(:second)
    prune(key, now)
    failures(key) < @max_failures
  rescue
    ArgumentError -> true
  end

  def record_failure(key) do
    now = System.system_time(:second)
    prune(key, now)
    :ets.insert(@table, {key, [now | timestamps(key)]})
    :ok
  rescue
    ArgumentError -> :ok
  end

  def reset(key) do
    :ets.delete(@table, key)
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp failures(key), do: length(timestamps(key))

  defp timestamps(key) do
    case :ets.lookup(@table, key) do
      [{^key, values}] -> values
      [] -> []
    end
  end

  defp prune(key, now) do
    values = Enum.filter(timestamps(key), &(now - &1 < @window_seconds))
    :ets.insert(@table, {key, values})
  end

  @impl true
  def init(:ok) do
    :ets.new(@table, [:named_table, :public, :set])
    {:ok, %{}}
  end
end
