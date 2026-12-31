defmodule Bunstead.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      BunsteadWeb.Telemetry,
      Bunstead.Repo,
      Bunstead.BootBackup,
      Bunstead.Accounts.LoginLimiter,
      {Registry, keys: :unique, name: Bunstead.Runtime.Registry},
      {DynamicSupervisor, name: Bunstead.Runtime.WorkerSupervisor, strategy: :one_for_one},
      {Task.Supervisor, name: Bunstead.Builder.TaskSupervisor},
      {Ecto.Migrator,
       repos: Application.fetch_env!(:bunstead, :ecto_repos), skip: skip_migrations?()},
      {DNSCluster, query: Application.get_env(:bunstead, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Bunstead.PubSub},
      # Start a worker by calling: Bunstead.Worker.start_link(arg)
      # {Bunstead.Worker, arg},
      # Start to serve requests, typically the last entry
      BunsteadWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Bunstead.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    BunsteadWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp skip_migrations?() do
    # By default, sqlite migrations are run when using a release
    System.get_env("RELEASE_NAME") == nil
  end
end
