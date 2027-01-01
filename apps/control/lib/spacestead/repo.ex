defmodule Spacestead.Repo do
  use Ecto.Repo,
    otp_app: :spacestead,
    adapter: Ecto.Adapters.SQLite3
end
