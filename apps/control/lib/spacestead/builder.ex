defmodule Spacestead.Builder do
  @moduledoc """
  Stage 4 AI builder: Plan / Build / Chat per app.

  Build loop: provider returns structured JSON file operations ->
  strict validation -> stage into a new immutable version over the
  current source -> Bun build -> on failure feed the error back for up
  to 2 repair attempts -> deploy (or await confirmation when the admin
  enabled confirm-before-deploy; rollback stays available either way).

  Runs are async under a Task supervisor, one active run per app
  (partial unique index), with budget pre-check, per-run timeout,
  usage/cost recording, secret redaction, and audit entries.
  """

  import Ecto.Query
  alias Spacestead.AI.{Config, Provider}
  alias Spacestead.Builder.{AuditEntry, Diff, GeneratedFiles, Message, Prompt, Run}
  alias Spacestead.Registry.App
  alias Spacestead.Repo
  alias Spacestead.Runtime

  @max_repairs 2

  def configured?, do: Config.configured?()
  def config, do: Config.effective()

  def list_messages(app, limit \\ 50) do
    Repo.all(
      from m in Message,
        where: m.app_id == ^app.id,
        order_by: [desc: m.inserted_at],
        limit: ^limit
    )
    |> Enum.reverse()
  end

  def list_runs(app, limit \\ 20) do
    Repo.all(
      from r in Run,
        where: r.app_id == ^app.id,
        order_by: [desc: r.inserted_at],
        limit: ^limit
    )
  end

  def latest_run(app), do: app |> list_runs(1) |> List.first()

  def active_run(app) do
    Repo.one(
      from r in Run,
        where: r.app_id == ^app.id and r.status in [:queued, :running],
        limit: 1
    )
  end

  @doc "Usage (tokens + estimated cost) for the current UTC month."
  def monthly_usage(now \\ DateTime.utc_now()) do
    start = DateTime.new!(Date.new!(now.year, now.month, 1), ~T[00:00:00], "Etc/UTC")

    usage =
      Repo.one(
        from r in Run,
          where: r.inserted_at >= ^start,
          select: %{
            runs: count(r.id),
            input_tokens: coalesce(sum(r.input_tokens), 0),
            output_tokens: coalesce(sum(r.output_tokens), 0),
            cost_microusd: coalesce(sum(r.cost_microusd), 0)
          }
      )

    # Surface how the cost figure is estimated (list price vs the
    # unknown-model fallback vs local/free) for the usage UI.
    Map.put(usage, :cost_estimate_label, cost_estimate_label())
  end

  defp cost_estimate_label do
    cfg = config()
    Provider.cost_estimate_label(cfg.model, cfg.base_url)
  rescue
    _ -> nil
  end

  def budget_exceeded?(config \\ config()) do
    cap = config.monthly_budget_cents

    cap > 0 and monthly_usage().cost_microusd >= cap * 10_000
  end

  @doc """
  Start a run. Options: `sync: true` executes inline (tests).
  Returns {:ok, run} | {:error, :not_configured | :budget_exceeded |
  :already_running | changeset}.
  """
  def start_run(user, %App{} = app, mode, prompt, opts \\ [])
      when mode in [:plan, :build, :chat] do
    cfg = config()
    prompt = prompt |> to_string() |> String.trim() |> String.slice(0, 8_000)

    cond do
      prompt == "" ->
        {:error, :empty_prompt}

      not Config.configured?(cfg) ->
        {:error, :not_configured}

      budget_exceeded?(cfg) ->
        {:error, :budget_exceeded}

      active_run(app) ->
        {:error, :already_running}

      true ->
        with {:ok, run} <-
               %Run{}
               |> Run.changeset(%{
                 app_id: app.id,
                 user_id: user.id,
                 mode: mode,
                 status: :queued,
                 prompt: prompt,
                 provider: cfg.provider,
                 model: cfg.model
               })
               |> Repo.insert() do
          insert_message!(app, run, user, :user, mode, prompt)
          audit(user, app, "builder.run_started", %{run_id: run.id, mode: mode, model: cfg.model})

          if Keyword.get(opts, :sync) do
            {:ok, execute_run(run.id)}
          else
            {:ok, _pid} =
              Task.Supervisor.start_child(Spacestead.Builder.TaskSupervisor, fn ->
                execute_run(run.id)
              end)

            {:ok, run}
          end
        else
          {:error, changeset} ->
            if Keyword.has_key?(changeset.errors, :app_id),
              do: {:error, :already_running},
              else: {:error, changeset}
        end
    end
  end

  @doc "Approve a plan: start a Build run carrying the plan."
  def approve_plan(user, app, %Run{mode: :plan} = plan_run) do
    prompt =
      "Implement this approved plan for the request: #{plan_run.prompt}\n\nPlan:\n#{plan_run.summary}"

    start_run(user, app, :build, prompt)
  end

  @doc "Confirm deployment of a built version awaiting confirmation."
  def confirm_deploy(user, app, %Run{status: :awaiting_confirmation} = run) do
    version = Enum.find(Runtime.list_versions(app), &(&1.id == run.version_id))

    case version && Runtime.deploy_version(app, version) do
      {:ok, _app, version} ->
        run = update_run!(run, %{status: :succeeded, finished_at: now()})
        audit(user, app, "builder.deployed", %{run_id: run.id, version: version.version})
        insert_message!(app, run, nil, :assistant, :build, "Deployed v#{version.version}.")
        {:ok, run}

      _ ->
        {:error, :cannot_deploy}
    end
  end

  def execute_run(run_id) do
    run = Repo.get!(Run, run_id)
    app = Repo.get!(App, run.app_id)
    cfg = config()
    run = update_run!(run, %{status: :running, started_at: now()})
    deadline = System.monotonic_time(:millisecond) + run_timeout_ms()

    result =
      case run.mode do
        :build -> build_loop(run, app, cfg, deadline, 0, nil)
        mode -> text_run(run, app, cfg, mode)
      end

    case result do
      {:ok, run} ->
        run

      {:error, run, message} ->
        message = Config.redact(message, cfg)
        run = update_run!(run, %{status: :failed, error: message, finished_at: now()})
        insert_message!(app, run, nil, :assistant, run.mode, "Failed: " <> message)
        audit(nil, app, "builder.run_failed", %{run_id: run.id, error: message})
        run
    end
  rescue
    e ->
      run = Repo.get(Run, run_id)

      if run do
        update_run!(run, %{
          status: :failed,
          error: Config.redact(Exception.message(e)),
          finished_at: now()
        })
      end
  end

  defp text_run(run, app, cfg, mode) do
    messages = [
      %{role: "system", content: Prompt.system_prompt(mode)},
      %{
        role: "user",
        content:
          "App: #{app.name} (#{app.slug})\n#{app.description}\n\n" <>
            Prompt.source_context(app, Runtime.current_version(app)) <>
            "\n\nRequest: " <> run.prompt
      }
    ]

    with {:ok, reply} <- Provider.complete(cfg, messages, timeout_ms: provider_timeout_ms()) do
      run = record_usage(run, cfg, reply)
      text = Config.redact(reply.text, cfg)
      run = update_run!(run, %{status: :succeeded, summary: text, finished_at: now()})
      insert_message!(app, run, nil, :assistant, mode, text)
      audit(nil, app, "builder.run_succeeded", %{run_id: run.id, mode: mode})
      {:ok, run}
    else
      {:error, message} -> {:error, run, message}
    end
  end

  defp build_loop(run, app, cfg, deadline, attempt, repair_context) do
    if System.monotonic_time(:millisecond) > deadline do
      {:error, run, "Builder run timed out"}
    else
      version = Runtime.current_version(app)

      user_content =
        "App: #{app.name} (#{app.slug})\n#{app.description}\n\n" <>
          Prompt.source_context(app, version) <>
          "\n\nRequest: " <>
          run.prompt <>
          if(repair_context,
            do:
              "\n\nYour previous attempt failed. Fix it and return the complete corrected JSON.\n" <>
                repair_context,
            else: ""
          )

      messages = [
        %{role: "system", content: Prompt.system_prompt(:build)},
        %{role: "user", content: user_content}
      ]

      with {:ok, reply} <-
             Provider.complete(cfg, messages,
               timeout_ms: provider_timeout_ms(),
               response_format: :json
             ) do
        run = record_usage(run, cfg, reply)
        run = update_run!(run, %{attempts: attempt + 1})

        case GeneratedFiles.parse_and_validate(reply.text) do
          {:error, message} ->
            repair_or_fail(run, app, cfg, deadline, attempt, "Validation failed: " <> message)

          {:ok, generated} ->
            diff = Diff.compute(Prompt.base_files(app, version), generated.files)

            case Runtime.create_generated_version(app, generated.files,
                   deploy: not cfg.confirm_before_deploy,
                   builder_run_id: run.id,
                   summary: generated.summary
                 ) do
              {:ok, _app, new_version} ->
                summary = Config.redact(generated.summary, cfg)

                status =
                  if cfg.confirm_before_deploy, do: :awaiting_confirmation, else: :succeeded

                run =
                  update_run!(run, %{
                    status: status,
                    summary: summary,
                    version_id: new_version.id,
                    diff_summary: diff.summary,
                    diff: diff.diff,
                    finished_at: if(status == :succeeded, do: now())
                  })

                verb =
                  if cfg.confirm_before_deploy,
                    do: "built v#{new_version.version}, awaiting your confirmation to deploy",
                    else: "deployed v#{new_version.version}"

                insert_message!(
                  app,
                  run,
                  nil,
                  :assistant,
                  :build,
                  summary <> "\n\n" <> verb <> ". Changes: " <> diff.summary,
                  %{"version" => new_version.version, "diff_summary" => diff.summary}
                )

                audit(nil, app, "builder.run_succeeded", %{
                  run_id: run.id,
                  version: new_version.version,
                  cost_microusd: run.cost_microusd,
                  confirm_before_deploy: cfg.confirm_before_deploy
                })

                {:ok, run}

              {:error, failed_version} ->
                repair_or_fail(
                  run,
                  app,
                  cfg,
                  deadline,
                  attempt,
                  "Build failed: #{failed_version.error}\n" <>
                    String.slice(failed_version.build_log || "", -3_000, 3_000)
                )
            end
        end
      else
        {:error, message} -> {:error, run, message}
      end
    end
  end

  defp repair_or_fail(run, app, cfg, deadline, attempt, context) do
    if attempt < @max_repairs do
      build_loop(run, app, cfg, deadline, attempt + 1, Config.redact(context, cfg))
    else
      {:error, run, "Build failed after #{attempt + 1} attempts. Last error: " <> context}
    end
  end

  defp record_usage(run, cfg, reply) do
    cost =
      Provider.estimate_cost_microusd(cfg.model, reply.input_tokens, reply.output_tokens,
        base_url: cfg.base_url
      )

    update_run!(run, %{
      input_tokens: run.input_tokens + reply.input_tokens,
      output_tokens: run.output_tokens + reply.output_tokens,
      cost_microusd: run.cost_microusd + cost
    })
  end

  defp insert_message!(app, run, user, role, mode, content, metadata \\ %{}) do
    %Message{}
    |> Message.changeset(%{
      app_id: app.id,
      run_id: run && run.id,
      user_id: user && user.id,
      role: role,
      mode: mode,
      content: String.slice(content, 0, 20_000),
      metadata: metadata
    })
    |> Repo.insert!()
  end

  defp audit(user, app, action, details) do
    %AuditEntry{}
    |> AuditEntry.changeset(%{
      user_id: user && user.id,
      app_id: app && app.id,
      action: action,
      details: details
    })
    |> Repo.insert()
  end

  defp update_run!(run, attrs) do
    {:ok, run} = run |> Run.changeset(attrs) |> Repo.update()
    run
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp run_timeout_ms,
    do: Application.get_env(:spacestead, :builder_run_timeout_ms, 10 * 60 * 1000)

  defp provider_timeout_ms,
    do: Application.get_env(:spacestead, :builder_provider_timeout_ms, 180_000)
end
