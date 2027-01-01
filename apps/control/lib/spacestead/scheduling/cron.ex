defmodule Spacestead.Scheduling.Cron do
  @moduledoc """
  Standard 5-field cron expressions: `minute hour day-of-month month
  day-of-week`.

  Supported syntax per field: `*`, lists (`1,15,30`), ranges (`1-5`),
  steps (`*/15`, `1-30/2`, `2/3` meaning `2-max/3`), and three-letter
  month (`JAN`..`DEC`) / weekday (`SUN`..`SAT`) names. Day-of-week
  accepts 0-7 where both 0 and 7 are Sunday.

  Day matching follows Vixie cron: when both day-of-month and
  day-of-week are restricted (not `*`), a day matches when *either*
  matches; otherwise both must match.
  """

  defstruct [
    :expression,
    :minutes,
    :hours,
    :days_of_month,
    :months,
    :days_of_week,
    dom_restricted?: false,
    dow_restricted?: false
  ]

  @type t :: %__MODULE__{}

  @month_names %{
    "JAN" => 1,
    "FEB" => 2,
    "MAR" => 3,
    "APR" => 4,
    "MAY" => 5,
    "JUN" => 6,
    "JUL" => 7,
    "AUG" => 8,
    "SEP" => 9,
    "OCT" => 10,
    "NOV" => 11,
    "DEC" => 12
  }

  @dow_names %{"SUN" => 0, "MON" => 1, "TUE" => 2, "WED" => 3, "THU" => 4, "FRI" => 5, "SAT" => 6}

  @fields [
    {:minutes, "minute", 0, 59, %{}},
    {:hours, "hour", 0, 23, %{}},
    {:days_of_month, "day-of-month", 1, 31, %{}},
    {:months, "month", 1, 12, @month_names},
    {:days_of_week, "day-of-week", 0, 7, @dow_names}
  ]

  @doc "Parse a cron expression. Returns `{:ok, %Cron{}}` or `{:error, message}`."
  def parse(expression) when is_binary(expression) do
    parts = expression |> String.trim() |> String.split(~r/\s+/, trim: true)

    if length(parts) != 5 do
      {:error,
       "must have 5 fields (minute hour day-of-month month day-of-week), got #{length(parts)}"}
    else
      @fields
      |> Enum.zip(parts)
      |> Enum.reduce_while({:ok, %__MODULE__{expression: String.trim(expression)}}, fn
        {{key, label, min, max, names}, part}, {:ok, cron} ->
          case parse_field(part, label, min, max, names) do
            {:ok, values} ->
              cron = Map.put(cron, key, normalize(key, values))

              cron =
                case key do
                  :days_of_month -> %{cron | dom_restricted?: part != "*"}
                  :days_of_week -> %{cron | dow_restricted?: part != "*"}
                  _ -> cron
                end

              {:cont, {:ok, cron}}

            {:error, _} = error ->
              {:halt, error}
          end
      end)
    end
  end

  def parse(_), do: {:error, "must be a cron expression string"}

  def valid?(expression), do: match?({:ok, _}, parse(expression))

  # Cron day-of-week 0 and 7 are both Sunday; internally ISO 1=Mon..7=Sun.
  defp normalize(:days_of_week, values),
    do:
      values
      |> Enum.map(fn
        0 -> 7
        n -> n
      end)
      |> MapSet.new()

  defp normalize(_, values), do: MapSet.new(values)

  defp parse_field(part, label, min, max, names) do
    part
    |> String.split(",", trim: false)
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, acc} ->
      case parse_item(String.trim(item), label, min, max, names) do
        {:ok, values} -> {:cont, {:ok, acc ++ values}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, []} -> {:error, "#{label} field is empty"}
      other -> other
    end
  end

  defp parse_item("", label, _min, _max, _names),
    do: {:error, "#{label} field has an empty list item"}

  defp parse_item(item, label, min, max, names) do
    with {:ok, base, step, stepped?} <- split_step(item, label),
         {:ok, lo, hi} <- base_range(base, label, min, max, names, stepped?) do
      {:ok, Enum.take_every(lo..hi, step)}
    end
  end

  defp split_step(item, label) do
    case String.split(item, "/") do
      [base] ->
        {:ok, base, 1, false}

      [base, step_str] ->
        case Integer.parse(step_str) do
          {step, ""} when step > 0 -> {:ok, base, step, true}
          _ -> {:error, "#{label} step #{inspect(step_str)} must be a positive integer"}
        end

      _ ->
        {:error, "#{label} field #{inspect(item)} is invalid"}
    end
  end

  defp base_range("*", _label, min, max, _names, _stepped?), do: {:ok, min, max}

  defp base_range(base, label, min, max, names, stepped?) do
    cond do
      String.contains?(base, "-") ->
        case String.split(base, "-") do
          [lo_str, hi_str] ->
            with {:ok, lo} <- value(lo_str, label, min, max, names),
                 {:ok, hi} <- value(hi_str, label, min, max, names) do
              if lo <= hi,
                do: {:ok, lo, hi},
                else: {:error, "#{label} range #{inspect(base)} starts after it ends"}
            end

          _ ->
            {:error, "#{label} range #{inspect(base)} is invalid"}
        end

      true ->
        # "2/3" means 2..max step 3 (Vixie); a bare "2" is just 2.
        case value(base, label, min, max, names) do
          {:ok, n} -> {:ok, n, if(stepped?, do: max, else: n)}
          error -> error
        end
    end
  end

  defp value(str, label, min, max, names) do
    up = String.upcase(str)

    cond do
      Map.has_key?(names, up) ->
        {:ok, names[up]}

      true ->
        case Integer.parse(str) do
          {n, ""} when n >= min and n <= max ->
            {:ok, n}

          {n, ""} ->
            {:error, "#{label} value #{n} is out of range #{min}-#{max}"}

          _ ->
            {:error, "#{label} value #{inspect(str)} is invalid"}
        end
    end
  end

  @doc """
  Does this cron match the given local date? (Time fields checked
  separately by the caller when enumerating a day's occurrences.)
  """
  def day_matches?(%__MODULE__{} = cron, %Date{} = date) do
    dom_match = MapSet.member?(cron.days_of_month, date.day)
    dow_match = MapSet.member?(cron.days_of_week, Date.day_of_week(date))

    month_match = MapSet.member?(cron.months, date.month)

    day_match =
      if cron.dom_restricted? and cron.dow_restricted? do
        dom_match or dow_match
      else
        dom_match and dow_match
      end

    month_match and day_match
  end

  @doc "Sorted {hour, minute} pairs this cron fires at on a matching day."
  def times_of_day(%__MODULE__{} = cron) do
    for hour <- Enum.sort(cron.hours), minute <- Enum.sort(cron.minutes), do: {hour, minute}
  end
end
