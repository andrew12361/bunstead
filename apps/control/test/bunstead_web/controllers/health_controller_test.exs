defmodule BunsteadWeb.HealthControllerTest do
  use BunsteadWeb.ConnCase

  test "GET /health reports ok when the database answers", %{conn: conn} do
    conn = get(conn, ~p"/health")

    assert %{
             "ok" => true,
             "service" => "bunstead",
             "stage" => "stage-2-accounts",
             "database" => "ok"
           } = json_response(conn, 200)
  end
end
