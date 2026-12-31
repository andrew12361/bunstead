defmodule BunsteadWeb.PageController do
  use BunsteadWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
