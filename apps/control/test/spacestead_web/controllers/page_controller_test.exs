defmodule SpacesteadWeb.PageControllerTest do
  use SpacesteadWeb.ConnCase

  test "GET / redirects to first-run setup before initialization", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert redirected_to(conn) == ~p"/setup"
  end
end
