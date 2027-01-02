defmodule Spacestead.Scheduling.Webhook do
  @moduledoc """
  Schedule notification delivery: when a schedule has a `webhook_url`,
  POST a JSON summary after each run finishes (succeeded or failed).

  Execution status and delivery status are separate (blueprint §5.8):
  the run row records `webhook_status` (`delivered` / `failed`),
  HTTP status code, error, and delivery time independently of whether
  the action itself succeeded. A webhook failure never changes the
  run's execution outcome, and delivery errors never raise into the
  executor.

  SSRF note: URLs are validated as http(s) with a host, but private /
  LAN addresses are deliberately allowed — notifying a home-automation
  endpoint on the LAN is the point in a trusted household. That means
  a schedule owner can make the control plane POST to LAN services;
  this is documented in docs/security.md and is one more reason
  Spacestead is for trusted users only. Redirects are not followed.
  """

  alias Spacestead.Repo
  alias Spacestead.Scheduling.{Schedule, ScheduleRun}

  @default_timeout_ms 5_000
  @max_error_chars 500
  @max_output_chars 8_192

  @doc "Validate a user-supplied webhook URL (blank means none)."
  def valid_url?(url) when is_binary(url) do
    case URI.parse(String.trim(url)) do
      %URI{scheme: scheme, host: host, userinfo: nil}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        not String.contains?(url, [" ", "\n", "\r", "\t"])

      _ ->
        false
    end
  end

  def valid_url?(_), do: false

  @doc """
  Deliver the webhook for a finished run, if configured. Returns the
  (possibly updated) run. No-op for skipped/running runs and
  schedules without a webhook URL.
  """
  def deliver(%Schedule{webhook_url: url} = schedule, %ScheduleRun{} = run)
      when is_binary(url) and url != "" and run.status in [:succeeded, :failed] do
    payload = payload(schedule, run)

    result =
      try do
        poster().(url, payload)
      rescue
        e -> {:error, Exception.message(e)}
      catch
        kind, reason -> {:error, "#{kind}: #{inspect(reason)}"}
      end

    attrs =
      case result do
        {:ok, status} when status in 200..299 ->
          %{
            webhook_status: :delivered,
            webhook_status_code: status,
            webhook_error: nil,
            webhook_delivered_at: now()
          }

        {:ok, status} ->
          %{
            webhook_status: :failed,
            webhook_status_code: status,
            webhook_error: "Webhook endpoint returned HTTP #{status}",
            webhook_delivered_at: now()
          }

        {:error, message} ->
          %{
            webhook_status: :failed,
            webhook_status_code: nil,
            webhook_error: message |> to_string() |> String.slice(0, @max_error_chars),
            webhook_delivered_at: now()
          }
      end

    case run |> ScheduleRun.changeset(attrs) |> Repo.update() do
      {:ok, run} -> run
      _ -> run
    end
  end

  def deliver(_schedule, run), do: run

  defp payload(schedule, run) do
    %{
      event: "schedule_run.completed",
      schedule: %{
        id: schedule.id,
        name: schedule.name,
        action: schedule.action_name,
        app_id: schedule.app_id,
        space_id: schedule.space_id
      },
      run: %{
        id: run.id,
        status: to_string(run.status),
        trigger: to_string(run.trigger),
        scheduled_for: iso(run.scheduled_for),
        finished_at: iso(run.finished_at),
        duration_ms: run.duration_ms,
        output: output_value(run.output_json),
        error: run.error
      }
    }
  end

  defp output_value(nil), do: nil

  defp output_value(json) do
    case Jason.decode(json) do
      {:ok, value} -> value
      _ -> String.slice(json, 0, @max_output_chars)
    end
  end

  defp iso(nil), do: nil
  defp iso(datetime), do: DateTime.to_iso8601(datetime)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  # Injectable for tests: fun(url, payload) -> {:ok, http_status} | {:error, msg}
  defp poster do
    Application.get_env(:spacestead, :schedule_webhook_poster) || (&post_json/2)
  end

  defp post_json(url, payload) do
    timeout =
      Application.get_env(:spacestead, :scheduling, [])
      |> Keyword.get(:webhook_timeout_ms, @default_timeout_ms)

    request = {
      String.to_charlist(url),
      [{~c"content-type", ~c"application/json"}, {~c"user-agent", ~c"spacestead-webhook"}],
      ~c"application/json",
      Jason.encode!(payload)
    }

    http_opts =
      [timeout: timeout, connect_timeout: min(timeout, 3_000), autoredirect: false]
      |> maybe_tls(url)

    case :httpc.request(:post, request, http_opts, body_format: :binary) do
      {:ok, {{_, status, _}, _headers, _body}} -> {:ok, status}
      {:error, reason} -> {:error, "Webhook request failed: #{inspect(reason)}"}
    end
  end

  defp maybe_tls(opts, "https://" <> _) do
    Keyword.put(opts, :ssl,
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      depth: 3,
      customize_hostname_check: [
        match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
      ]
    )
  end

  defp maybe_tls(opts, _url), do: opts
end
