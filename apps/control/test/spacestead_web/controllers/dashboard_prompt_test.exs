defmodule SpacesteadWeb.DashboardPromptTest do
  use SpacesteadWeb.ConnCase

  alias Spacestead.{Accounts, Fixtures, Registry}

  defp log_in(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  test "home is prompt-first with honest stage labels", %{conn: conn} do
    %{user: admin} = Fixtures.setup_admin!()
    body = conn |> log_in(admin) |> get("/") |> html_response(200)

    assert body =~ "What do you want to build?"
    assert body =~ "Your projects"
    assert body =~ "Templates"
    assert body =~ ~s(href="/templates")
    assert body =~ ~s(action="/search")
    assert body =~ "Schedules"
    assert body =~ ~s(href="/schedules")
    refute body =~ "Schedules <span"
    assert body =~ "draft project"
    assert body =~ "No AI provider configured"
  end

  test "prompt creates a draft project carrying the prompt", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()

    conn =
      conn
      |> log_in(admin)
      |> post("/prompt", %{
        "prompt" => %{"body" => "Build a dashboard that tracks home energy use"}
      })

    assert redirected_to(conn) =~ "/spaces/#{space.id}/apps/"
    [app] = Registry.list_apps(space)
    assert app.status == :draft
    assert app.description == "Build a dashboard that tracks home energy use"
    assert app.name == "Dashboard That Tracks Home Energy Use"
  end

  test "duplicate prompt names get distinct slugs", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()
    params = %{"prompt" => %{"body" => "Build a chore board"}}

    conn |> log_in(admin) |> post("/prompt", params)
    build_conn() |> log_in(admin) |> post("/prompt", params)

    slugs = space |> Registry.list_apps() |> Enum.map(& &1.slug) |> Enum.sort()
    assert slugs == ["chore-board", "chore-board-2"]
  end

  test "empty prompt is rejected", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()
    conn = conn |> log_in(admin) |> post("/prompt", %{"prompt" => %{"body" => "  "}})
    assert redirected_to(conn) == "/"
    assert Registry.list_apps(space) == []
  end

  test "settings hub links implemented platform sections", %{conn: conn} do
    %{user: admin} = Fixtures.setup_admin!()
    body = conn |> log_in(admin) |> get("/settings") |> html_response(200)

    assert body =~ "People &amp; invites"
    assert body =~ "AI providers"
    assert body =~ ~s(href="/settings/secrets")
    assert body =~ ~s(href="/settings/backups")
    assert body =~ ~s(href="/settings/audit")
    assert body =~ ~s(href="/settings/system")
    assert body =~ ~s(href="/search")
    assert body =~ "Schedules"
    assert body =~ "Stage 5 · active"
  end

  test "app workspace has real tabs including Schedules (Stage 5)", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()
    {:ok, app} = Registry.create_app(admin, space.id, %{"name" => "Weather"})

    body =
      conn
      |> log_in(admin)
      |> get("/spaces/#{space.id}/apps/#{app.id}")
      |> html_response(200)

    assert body =~ "Preview"
    assert body =~ "Deploy template"
    assert body =~ "No AI provider configured"
    assert body =~ "tab=schedules"
    refute body =~ "Schedules <span"
  end
end
