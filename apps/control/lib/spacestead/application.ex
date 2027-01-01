defmodule Spacestead.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      SpacesteadWeb.Telemetry,
      Spacestead.Repo,
      Spacestead.BootBackup,
      Spacestead.Accounts.LoginLimiter,
      {Registry, keys: :unique, name: Spacestead.Runtime.Registry},
      {DynamicSupervisor, name: Spacestead.Runtime.WorkerSupervisor, strategy: :one_for_one},
      {Task.Supervisor, name: Spacestead.Builder.TaskSupervisor},
      {Task.Supervisor, name: Spacestead.Scheduling.TaskSupervisor},
      {Ecto.Migrator,
       repos: Application.fetch_env!(:spacestead, :ecto_repos), skip: skip_migrations?()},
      {DNSCluster, query: Application.get_env(:spacestead, :dns_cluster_query) || :ignore},
      # Stage 5 scheduler (after migrations); disabled in test env.
      scheduler_child(),
      {Phoenix.PubSub, name: Spacestead.PubSub},
      # Start a worker by calling: Spacestead.Worker.start_link(arg)
      # {Spacestead.Worker, arg},
      # Start to serve requests, typically the last entry
      SpacesteadWeb.Endpoint
    ]

    children = Enum.reject(children, &is_nil/1)

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Spacestead.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SpacesteadWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp scheduler_child do
    if Keyword.get(Application.get_env(:spacestead, :scheduling, []), :enabled, true) do
      Spacestead.Scheduling.Scheduler
    end
  end

  defp skip_migrations?() do
    # By default, sqlite migrations are run when using a release
    System.get_env("RELEASE_NAME") == nil
  end
end
