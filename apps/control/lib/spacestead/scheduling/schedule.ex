defmodule Spacestead.Scheduling.Schedule do
  @moduledoc """
  A schedule definition: invoke `action_name` with `args` on an app,
  on a one-time / interval / daily / weekly / monthly / cron cadence
  in an IANA timezone. `next_run_at` is always UTC; `nil` when the
  schedule is disabled or has no future occurrence.
  """
  use Ecto.Schema
  import Ecto.Changeset
  alias Spacestead.Scheduling.{Cron, Timing}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @kinds [:one_time, :interval, :daily, :weekly, :monthly, :cron]
  @max_args_bytes 16_384
  @min_interval_seconds 60
  @max_interval_seconds 31_536_000

  schema "schedules" do
    field :name, :string
    field :action_name, :string
    field :args, :map, default: %{}
    field :kind, Ecto.Enum, values: @kinds
    field :run_at, :utc_datetime
    field :interval_seconds, :integer
    field :time_of_day, :time
    # Comma-separated ISO weekdays (1 = Monday .. 7 = Sunday).
    field :days_of_week, :string
    field :day_of_month, :integer
    field :cron_expression, :string
    field :timezone, :string, default: "UTC"
    field :enabled, :boolean, default: true
    field :next_run_at, :utc_datetime
    field :last_run_at, :utc_datetime
    field :overlap_policy, Ecto.Enum, values: [:skip, :allow], default: :skip
    field :missed_run_policy, Ecto.Enum, values: [:skip, :run_once], default: :run_once
    # Optional notification webhook, POSTed after each finished run.
    field :webhook_url, :string
    belongs_to :owner, Spacestead.Accounts.User
    belongs_to :space, Spacestead.Spaces.Space
    belongs_to :app, Spacestead.Registry.App
    has_many :runs, Spacestead.Scheduling.ScheduleRun
    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds
  def max_args_bytes, do: @max_args_bytes
  def min_interval_seconds, do: @min_interval_seconds

  @doc """
  Changeset for user-supplied definition fields. Owner/space/app and
  next/last run are set programmatically by the context, never cast.

  Options: `:require_future_run_at` — reject a one-time `run_at` that
  is not in the future (creation, enabling, or changing `run_at`);
  editing other fields of an already-fired one-time schedule stays
  allowed.
  """
  def changeset(schedule, attrs, opts \\ []) do
    schedule
    |> cast(attrs, [
      :name,
      :action_name,
      :args,
      :kind,
      :run_at,
      :interval_seconds,
      :time_of_day,
      :days_of_week,
      :day_of_month,
      :cron_expression,
      :timezone,
      :enabled,
      :overlap_policy,
      :missed_run_policy,
      :webhook_url
    ])
    |> update_change(:name, &trim/1)
    |> update_change(:action_name, &trim/1)
    |> update_change(:timezone, fn tz -> trim(tz) || "UTC" end)
    |> update_change(:cron_expression, &trim/1)
    |> update_change(:webhook_url, fn url ->
      if trim(url) in [nil, ""], do: nil, else: trim(url)
    end)
    |> validate_required([:name, :action_name, :kind, :timezone])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_format(
      :action_name,
      ~r/\A[A-Za-z_][A-Za-z0-9_-]*(\.[A-Za-z_][A-Za-z0-9_-]*)*\z/,
      message: "must be an action name like refreshDashboard"
    )
    |> validate_length(:action_name, max: 128)
    |> validate_timezone()
    |> validate_args()
    |> validate_kind_fields(opts)
    |> validate_webhook_url()
  end

  defp validate_webhook_url(changeset) do
    case get_field(changeset, :webhook_url) do
      nil ->
        changeset

      url ->
        if Spacestead.Scheduling.Webhook.valid_url?(url) do
          changeset
        else
          add_error(changeset, :webhook_url, "must be an http(s) URL")
        end
    end
  end

  defp trim(nil), do: nil
  defp trim(value) when is_binary(value), do: String.trim(value)
  defp trim(value), do: value

  defp validate_timezone(changeset) do
    timezone = get_field(changeset, :timezone)

    if timezone && not Timing.valid_timezone?(timezone) do
      add_error(changeset, :timezone, "must be an IANA timezone like America/New_York or UTC")
    else
      changeset
    end
  end

  defp validate_args(changeset) do
    args = get_field(changeset, :args)

    cond do
      is_nil(args) ->
        changeset

      not is_map(args) ->
        add_error(changeset, :args, "must be a JSON object")

      byte_size(Jason.encode!(args)) > @max_args_bytes ->
        add_error(changeset, :args, "is too large (max #{@max_args_bytes} bytes of JSON)")

      true ->
        changeset
    end
  rescue
    _ -> add_error(changeset, :args, "must be JSON-encodable")
  end

  defp validate_kind_fields(changeset, opts) do
    case get_field(changeset, :kind) do
      :one_time ->
        changeset
        |> validate_required([:run_at])
        |> validate_future_run_at(opts)

      :interval ->
        changeset
        |> validate_required([:interval_seconds])
        |> validate_number(:interval_seconds,
          greater_than_or_equal_to: @min_interval_seconds,
          less_than_or_equal_to: @max_interval_seconds,
          message: "must be between #{@min_interval_seconds} and #{@max_interval_seconds} seconds"
        )

      :daily ->
        validate_required(changeset, [:time_of_day])

      :weekly ->
        changeset
        |> validate_required([:time_of_day, :days_of_week])
        |> validate_days_of_week()

      :monthly ->
        changeset
        |> validate_required([:time_of_day, :day_of_month])
        |> validate_number(:day_of_month, greater_than_or_equal_to: 1, less_than_or_equal_to: 31)

      :cron ->
        changeset
        |> validate_required([:cron_expression])
        |> validate_cron()

      _ ->
        changeset
    end
  end

  defp validate_future_run_at(changeset, opts) do
    run_at = get_field(changeset, :run_at)

    if (Keyword.get(opts, :require_future_run_at, false) and run_at) &&
         DateTime.compare(run_at, DateTime.utc_now()) != :gt do
      add_error(changeset, :run_at, "must be in the future")
    else
      changeset
    end
  end

  defp validate_days_of_week(changeset) do
    days = Timing.days_of_week(%{days_of_week: get_field(changeset, :days_of_week)})

    if days != [] and Enum.all?(days, &(&1 in 1..7)) do
      changeset
    else
      add_error(changeset, :days_of_week, "must select at least one weekday")
    end
  end

  defp validate_cron(changeset) do
    case Cron.parse(get_field(changeset, :cron_expression) || "") do
      {:ok, _} -> changeset
      {:error, message} -> add_error(changeset, :cron_expression, message)
    end
  end
end
