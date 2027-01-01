defmodule Spacestead.Scheduling.Timing do
  @moduledoc """
  Next-occurrence computation for every schedule kind, in the
  schedule's IANA timezone, returned as UTC `DateTime`s.

  DST rules (documented behavior, covered by tests):

  - A local time that does not exist (spring-forward gap) shifts
    forward by the gap: daily 02:30 on the US spring-forward day runs
    at 03:30 local.
  - A local time that occurs twice (fall-back) runs at the first
    occurrence only.
  - Monthly schedules on a day a month does not have (e.g. the 31st
    in February) skip that month rather than clamping.
  """

  alias Spacestead.Scheduling.Cron

  @doc "Is `timezone` a known IANA zone (or UTC)?"
  def valid_timezone?(timezone) when is_binary(timezone) do
    timezone == "UTC" or Tzdata.zone_exists?(timezone)
  end

  def valid_timezone?(_), do: false

  @doc """
  Convert a naive local datetime in `timezone` to UTC, applying the
  DST rules above. Returns `{:ok, utc}` or `{:error, reason}`.
  """
  def local_to_utc(%NaiveDateTime{} = naive, timezone) do
    case DateTime.from_naive(naive, timezone) do
      {:ok, datetime} ->
        {:ok, to_utc(datetime)}

      {:ambiguous, first, _second} ->
        {:ok, to_utc(first)}

      {:gap, before_gap, after_gap} ->
        gap_seconds =
          abs(
            after_gap.utc_offset + after_gap.std_offset -
              (before_gap.utc_offset + before_gap.std_offset)
          )

        shifted = NaiveDateTime.add(naive, gap_seconds, :second)

        case DateTime.from_naive(shifted, timezone) do
          {:ok, datetime} -> {:ok, to_utc(datetime)}
          {:ambiguous, first, _} -> {:ok, to_utc(first)}
          {:gap, _, after_gap} -> {:ok, to_utc(after_gap)}
          {:error, reason} -> {:error, reason}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  The first occurrence strictly after `from` (UTC), or `nil` when the
  schedule has no future occurrence (a one-time schedule in the past).
  `schedule` is a map/struct with the schedule definition fields.
  """
  def next_after(schedule, %DateTime{} = from) do
    case schedule.kind do
      :one_time ->
        if schedule.run_at && DateTime.compare(schedule.run_at, from) == :gt,
          do: schedule.run_at

      :interval ->
        DateTime.add(from, schedule.interval_seconds, :second)

      :daily ->
        next_daily(schedule, from, fn _date -> true end)

      :weekly ->
        days = days_of_week(schedule)
        next_daily(schedule, from, fn date -> Date.day_of_week(date) in days end)

      :monthly ->
        next_monthly(schedule, from)

      :cron ->
        case Cron.parse(schedule.cron_expression || "") do
          {:ok, cron} -> next_cron(cron, schedule.timezone, from)
          {:error, _} -> nil
        end
    end
  end

  @doc "ISO weekdays (1=Mon..7=Sun) from a schedule's stored list/string."
  def days_of_week(%{days_of_week: days}) when is_list(days), do: days

  def days_of_week(%{days_of_week: days}) when is_binary(days) do
    days
    |> String.split(",", trim: true)
    |> Enum.flat_map(fn part ->
      case Integer.parse(String.trim(part)) do
        {n, ""} -> [n]
        _ -> []
      end
    end)
  end

  def days_of_week(_), do: []

  # Daily/weekly: scan local dates starting from `from`'s local date.
  defp next_daily(schedule, from, date_matches?) do
    start_date = from |> DateTime.shift_zone!(schedule.timezone) |> DateTime.to_date()

    Enum.find_value(0..370, fn offset ->
      date = Date.add(start_date, offset)

      if date_matches?.(date) do
        candidate = local_candidate(date, schedule.time_of_day, schedule.timezone)
        if candidate && DateTime.compare(candidate, from) == :gt, do: candidate
      end
    end)
  end

  defp next_monthly(schedule, from) do
    local = DateTime.shift_zone!(from, schedule.timezone)

    Enum.find_value(0..24, fn offset ->
      {year, month} = add_months(local.year, local.month, offset)

      with {:ok, date} <- Date.new(year, month, schedule.day_of_month),
           candidate when not is_nil(candidate) <-
             local_candidate(date, schedule.time_of_day, schedule.timezone),
           :gt <- DateTime.compare(candidate, from) do
        candidate
      else
        _ -> nil
      end
    end)
  end

  defp add_months(year, month, offset) do
    total = year * 12 + (month - 1) + offset
    {div(total, 12), rem(total, 12) + 1}
  end

  # Cron: scan local dates (up to ~5 years, covering Feb 29), and on a
  # matching day enumerate its sorted times. Candidates are converted
  # with the DST rules, so gap times shift forward and ambiguous times
  # fire once (first occurrence).
  defp next_cron(cron, timezone, from) do
    start_date = from |> DateTime.shift_zone!(timezone) |> DateTime.to_date()
    times = Cron.times_of_day(cron)

    Enum.find_value(0..(366 * 5), fn offset ->
      date = Date.add(start_date, offset)

      if Cron.day_matches?(cron, date) do
        Enum.find_value(times, fn {hour, minute} ->
          candidate = local_candidate(date, Time.new!(hour, minute, 0), timezone)
          if candidate && DateTime.compare(candidate, from) == :gt, do: candidate
        end)
      end
    end)
  end

  defp local_candidate(date, %Time{} = time, timezone) do
    case local_to_utc(NaiveDateTime.new!(date, time), timezone) do
      {:ok, utc} -> DateTime.truncate(utc, :second)
      {:error, _} -> nil
    end
  end

  defp local_candidate(_date, _time, _timezone), do: nil

  defp to_utc(datetime),
    do: datetime |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)
end
