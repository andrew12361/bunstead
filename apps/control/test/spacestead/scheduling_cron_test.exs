defmodule Spacestead.SchedulingCronTest do
  use ExUnit.Case, async: true

  alias Spacestead.Scheduling.{Cron, Timing}

  defp schedule(attrs) do
    Map.merge(
      %{
        kind: :daily,
        timezone: "UTC",
        run_at: nil,
        interval_seconds: nil,
        time_of_day: ~T[07:30:00],
        days_of_week: nil,
        day_of_month: nil,
        cron_expression: nil
      },
      attrs
    )
  end

  describe "cron parser" do
    test "parses stars, lists, ranges, steps, and names" do
      assert {:ok, cron} = Cron.parse("*/15 9-17 1,15 JAN-MAR MON-FRI")
      assert cron.minutes == MapSet.new([0, 15, 30, 45])
      assert cron.hours == MapSet.new(9..17)
      assert cron.days_of_month == MapSet.new([1, 15])
      assert cron.months == MapSet.new([1, 2, 3])
      assert cron.days_of_week == MapSet.new([1, 2, 3, 4, 5])
      assert cron.dom_restricted?
      assert cron.dow_restricted?
    end

    test "bare value with step means value..max, Sunday is 0 and 7" do
      assert {:ok, cron} = Cron.parse("2/20 * * * 0,7")
      assert cron.minutes == MapSet.new([2, 22, 42])
      assert cron.days_of_week == MapSet.new([7])
    end

    test "rejects invalid expressions with field errors" do
      assert {:error, message} = Cron.parse("* * * *")
      assert message =~ "5 fields"
      assert {:error, message} = Cron.parse("61 * * * *")
      assert message =~ "minute"
      assert {:error, message} = Cron.parse("* 24 * * *")
      assert message =~ "hour"
      assert {:error, message} = Cron.parse("* * 0 * *")
      assert message =~ "day-of-month"
      assert {:error, message} = Cron.parse("* * * 13 *")
      assert message =~ "month"
      assert {:error, message} = Cron.parse("* * * * 8")
      assert message =~ "day-of-week"
      assert {:error, _} = Cron.parse("*/0 * * * *")
      assert {:error, _} = Cron.parse("5-2 * * * *")
      assert {:error, _} = Cron.parse("soon * * * *")
      assert {:error, _} = Cron.parse("")
      refute Cron.valid?("not cron")
      assert Cron.valid?("0 7 * * *")
    end
  end

  describe "cron next occurrence" do
    test "next minute/hour/day boundaries in UTC" do
      cron = schedule(%{kind: :cron, cron_expression: "*/15 9-17 * * MON-FRI"})
      # 2027-01-01 is a Friday.
      assert Timing.next_after(cron, ~U[2027-01-01 09:07:00Z]) == ~U[2027-01-01 09:15:00Z]
      assert Timing.next_after(cron, ~U[2027-01-01 17:45:00Z]) == ~U[2027-01-04 09:00:00Z]
    end

    test "day-of-month/day-of-week use Vixie OR semantics when both restricted" do
      # 1st of month OR Monday: from Fri 2027-01-01 08:00, next is Mon Jan 4.
      cron = schedule(%{kind: :cron, cron_expression: "0 7 1 * MON"})
      assert Timing.next_after(cron, ~U[2027-01-01 08:00:00Z]) == ~U[2027-01-04 07:00:00Z]
      # From Jan 31, next is Feb 1 (dom) even though it is a Monday too;
      # from Feb 2 the next Monday (Feb 8) wins over Mar 1.
      assert Timing.next_after(cron, ~U[2027-02-02 08:00:00Z]) == ~U[2027-02-08 07:00:00Z]
    end

    test "leap day cron finds Feb 29 years ahead" do
      cron = schedule(%{kind: :cron, cron_expression: "0 0 29 2 *"})
      assert Timing.next_after(cron, ~U[2027-03-01 00:00:00Z]) == ~U[2028-02-29 00:00:00Z]
    end

    test "impossible cron has no next occurrence" do
      cron = schedule(%{kind: :cron, cron_expression: "0 0 30 2 *"})
      assert Timing.next_after(cron, ~U[2027-01-01 00:00:00Z]) == nil
    end
  end

  describe "daily/weekly/monthly/interval/one-time next" do
    test "daily before and after today's time" do
      daily = schedule(%{})
      assert Timing.next_after(daily, ~U[2027-01-01 06:00:00Z]) == ~U[2027-01-01 07:30:00Z]
      assert Timing.next_after(daily, ~U[2027-01-01 07:30:00Z]) == ~U[2027-01-02 07:30:00Z]
    end

    test "weekly picks the next selected weekday" do
      # Mondays and Wednesdays; 2027-01-01 is a Friday.
      weekly = schedule(%{kind: :weekly, days_of_week: "1,3"})
      assert Timing.next_after(weekly, ~U[2027-01-01 06:00:00Z]) == ~U[2027-01-04 07:30:00Z]
      assert Timing.next_after(weekly, ~U[2027-01-04 07:30:00Z]) == ~U[2027-01-06 07:30:00Z]
    end

    test "monthly skips months without the day" do
      monthly = schedule(%{kind: :monthly, day_of_month: 31})
      assert Timing.next_after(monthly, ~U[2027-01-31 07:30:00Z]) == ~U[2027-03-31 07:30:00Z]
      assert Timing.next_after(monthly, ~U[2027-03-31 07:30:00Z]) == ~U[2027-05-31 07:30:00Z]
    end

    test "interval adds seconds; one-time only when future" do
      interval = schedule(%{kind: :interval, interval_seconds: 3600})
      assert Timing.next_after(interval, ~U[2027-01-01 00:00:00Z]) == ~U[2027-01-01 01:00:00Z]

      one_time = schedule(%{kind: :one_time, run_at: ~U[2027-06-01 12:00:00Z]})
      assert Timing.next_after(one_time, ~U[2027-01-01 00:00:00Z]) == ~U[2027-06-01 12:00:00Z]
      assert Timing.next_after(one_time, ~U[2027-06-01 12:00:00Z]) == nil
    end
  end

  describe "timezones and DST (America/New_York)" do
    test "daily time converts through the zone offset" do
      daily = schedule(%{timezone: "America/New_York"})
      # Winter EST (UTC-5): 07:30 local = 12:30 UTC.
      assert Timing.next_after(daily, ~U[2027-01-01 00:00:00Z]) == ~U[2027-01-01 12:30:00Z]
      # Summer EDT (UTC-4): 07:30 local = 11:30 UTC.
      assert Timing.next_after(daily, ~U[2027-07-01 00:00:00Z]) == ~U[2027-07-01 11:30:00Z]
    end

    test "spring-forward nonexistent 02:30 shifts forward to 03:30 local" do
      daily = schedule(%{timezone: "America/New_York", time_of_day: ~T[02:30:00]})
      # 2026-03-08 clocks jump 02:00 -> 03:00 EDT; 03:30 EDT = 07:30 UTC.
      assert Timing.next_after(daily, ~U[2026-03-07 12:00:00Z]) == ~U[2026-03-08 07:30:00Z]
      # The following day is back to 02:30 EDT = 06:30 UTC.
      assert Timing.next_after(daily, ~U[2026-03-08 07:30:00Z]) == ~U[2026-03-09 06:30:00Z]
    end

    test "fall-back ambiguous 01:30 runs at the first occurrence only" do
      daily = schedule(%{timezone: "America/New_York", time_of_day: ~T[01:30:00]})
      # 2026-11-01 01:30 occurs in EDT (05:30 UTC) then EST (06:30 UTC).
      assert Timing.next_after(daily, ~U[2026-10-31 12:00:00Z]) == ~U[2026-11-01 05:30:00Z]
      # After the first occurrence, the next is tomorrow — not the repeat.
      assert Timing.next_after(daily, ~U[2026-11-01 05:45:00Z]) == ~U[2026-11-02 06:30:00Z]
    end

    test "cron in a timezone follows the same DST rules" do
      cron =
        schedule(%{kind: :cron, timezone: "America/New_York", cron_expression: "30 2 * * *"})

      assert Timing.next_after(cron, ~U[2026-03-07 12:00:00Z]) == ~U[2026-03-08 07:30:00Z]
    end

    test "local_to_utc and timezone validation" do
      assert {:ok, ~U[2026-03-08 07:30:00Z]} =
               Timing.local_to_utc(~N[2026-03-08 02:30:00], "America/New_York")

      assert {:ok, ~U[2026-11-01 05:30:00Z]} =
               Timing.local_to_utc(~N[2026-11-01 01:30:00], "America/New_York")

      assert Timing.valid_timezone?("UTC")
      assert Timing.valid_timezone?("America/New_York")
      refute Timing.valid_timezone?("Bogus/Zone")
      refute Timing.valid_timezone?("")
    end
  end
end
