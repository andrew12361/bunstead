defmodule SpacesteadWeb.PageController do
  use SpacesteadWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
