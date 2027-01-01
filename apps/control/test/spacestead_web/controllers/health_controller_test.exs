defmodule SpacesteadWeb.HealthControllerTest do
  use SpacesteadWeb.ConnCase

  test "GET /health reports ok when the database answers", %{conn: conn} do
    conn = get(conn, ~p"/health")

    assert %{
             "ok" => true,
             "service" => "spacestead",
             "stage" => "stage-5-scheduling",
             "database" => "ok"
           } = json_response(conn, 200)
  end
end
