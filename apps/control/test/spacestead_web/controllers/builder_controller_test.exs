defmodule SpacesteadWeb.BuilderControllerTest do
  use SpacesteadWeb.ConnCase, async: false
  alias Spacestead.{Accounts, Fixtures, Registry, Settings}

  setup do
    tmp =
      Path.join(System.tmp_dir!(), "spacestead-web-builder-#{System.unique_integer([:positive])}")

    File.mkdir_p!(tmp)
    prev_runtime = Application.get_env(:spacestead, :runtime, [])
    prev_provider = Application.get_env(:spacestead, :ai_provider_module)

    Application.put_env(:spacestead, :runtime,
      data_dir: tmp,
      health_check: false,
      worker_command: {"/bin/sh", ["-c", "sleep 30"]},
      idle_timeout_ms: 60_000,
      build_fun: fn _source, dist ->
        File.mkdir_p!(Path.join(dist, "client"))
        File.mkdir_p!(Path.join(dist, "server"))
        File.write!(Path.join(dist, "client/index.html"), "<h1>built</h1>")
        File.write!(Path.join(dist, "server/actions.js"), "// built")
        {:ok, "ok"}
      end
    )

    Application.put_env(:spacestead, :ai_provider_module, Spacestead.FakeAIProvider)

    on_exit(fn ->
      Application.put_env(:spacestead, :runtime, prev_runtime)
      Application.put_env(:spacestead, :ai_provider_module, prev_provider)
      File.rm_rf!(tmp)
    end)

    :ok
  end

  defp log_in(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  defp configure_ai do
    {:ok, _} =
      Settings.update_ai_settings(%{
        "ai_provider" => "anthropic",
        "ai_model" => "claude-sonnet-4-5",
        "api_key" => "sk-test-secret-key-1234"
      })
  end

  test "settings AI section is admin-only and never renders the key", %{conn: conn} do
    %{user: admin} = Fixtures.setup_admin!()
    configure_ai()

    body = conn |> log_in(admin) |> get("/settings") |> html_response(200)
    assert body =~ "AI providers"
    assert body =~ "••••1234"
    refute body =~ "sk-test-secret-key-1234"
    assert body =~ "Test connection"

    %{user: member} = Fixtures.invite_member!(admin)
    body = build_conn() |> log_in(member) |> get("/settings") |> html_response(200)
    refute body =~ "Save AI settings"
    refute body =~ "sk-test"

    conn =
      build_conn()
      |> log_in(member)
      |> post("/settings/ai", %{"ai" => %{"ai_provider" => "openai", "ai_model" => "x"}})

    assert redirected_to(conn) == "/settings"
    assert Settings.get().ai_provider == "anthropic"
  end

  test "prompt home starts a build when provider configured", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()
    configure_ai()

    conn =
      conn
      |> log_in(admin)
      |> post("/prompt", %{"prompt" => %{"body" => "Build a chore board"}})

    assert redirected_to(conn) =~ "/spaces/#{space.id}/apps/"
    [app] = Registry.list_apps(space)
    run = wait_for_run(app)
    assert run.mode == :build
    assert run.status == :succeeded
    Spacestead.Runtime.Worker.stop(app.id)
  end

  test "builder endpoints enforce ownership", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()
    configure_ai()
    {:ok, app} = Registry.create_app(admin, space.id, %{"name" => "Private"})
    %{user: member} = Fixtures.invite_member!(admin)

    conn =
      conn
      |> log_in(member)
      |> post("/spaces/#{space.id}/apps/#{app.id}/builder", %{
        "builder" => %{"mode" => "build", "prompt" => "steal it"}
      })

    assert response(conn, 404)

    conn =
      build_conn()
      |> log_in(member)
      |> get("/spaces/#{space.id}/apps/#{app.id}/builder/status")

    assert json_response(conn, 404)
  end

  test "workspace shows builder chat modes when configured", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()
    configure_ai()
    {:ok, app} = Registry.create_app(admin, space.id, %{"name" => "Board"})

    body =
      conn
      |> log_in(admin)
      |> get("/spaces/#{space.id}/apps/#{app.id}")
      |> html_response(200)

    assert body =~ "Plan"
    assert body =~ "Build"
    assert body =~ "Chat"
    assert body =~ "Ask for a change"
    refute body =~ "No AI provider configured"
  end

  defp wait_for_run(app, tries \\ 50) do
    run = Spacestead.Builder.latest_run(app)

    if run && run.status in [:queued, :running] && tries > 0 do
      Process.sleep(100)
      wait_for_run(app, tries - 1)
    else
      run
    end
  end
end
