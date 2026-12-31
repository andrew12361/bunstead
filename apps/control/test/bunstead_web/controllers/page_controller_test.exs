defmodule BunsteadWeb.PageControllerTest do
  use BunsteadWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Your homestead for AI-built apps."
  end
end
