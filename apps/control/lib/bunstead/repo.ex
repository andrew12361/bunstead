defmodule Bunstead.Repo do
  use Ecto.Repo,
    otp_app: :bunstead,
    adapter: Ecto.Adapters.SQLite3
end
