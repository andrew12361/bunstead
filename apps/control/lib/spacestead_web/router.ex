defmodule SpacesteadWeb.Router do
  use SpacesteadWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SpacesteadWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug SpacesteadWeb.Plugs.UserAuth, :fetch_current_user
    plug SpacesteadWeb.Plugs.UserAuth, :require_setup_or_auth
  end

  pipeline :authenticated do
    plug SpacesteadWeb.Plugs.UserAuth, :require_authenticated_user
  end

  # App gateway: session auth, no CSRF (same-origin check in controller,
  # SameSite=Lax cookie), JSON + static responses.
  pipeline :gateway do
    plug :fetch_session
    # require_authenticated_user put_flash/3s before redirecting to
    # /login; without fetching flash that raised (500) for logged-out
    # gateway requests.
    plug :fetch_live_flash
    plug SpacesteadWeb.Plugs.UserAuth, :fetch_current_user
    plug SpacesteadWeb.Plugs.UserAuth, :require_authenticated_user
  end

  pipeline :admin do
    plug SpacesteadWeb.Plugs.UserAuth, :require_admin
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", SpacesteadWeb do
    pipe_through :api

    get "/health", HealthController, :index
  end

  scope "/", SpacesteadWeb do
    pipe_through :browser

    get "/setup", AuthController, :setup
    post "/setup", AuthController, :create_setup
    get "/login", AuthController, :login
    post "/login", AuthController, :create_login
    post "/logout", AuthController, :logout
    get "/register/:token", AuthController, :register
    post "/register/:token", AuthController, :create_register
  end

  scope "/", SpacesteadWeb do
    pipe_through [:browser, :authenticated]

    get "/", DashboardController, :home
    post "/prompt", DashboardController, :create_prompt
    get "/settings", DashboardController, :settings
    post "/settings", DashboardController, :update_settings

    resources "/schedules", ScheduleController, except: [:show]
    post "/schedules/:id/toggle", ScheduleController, :toggle
    post "/schedules/:id/run", ScheduleController, :run

    # --- workspace/builder routes (code edit, ZIP import, templates) ---
    # Declared before the app resources so "import" is not captured as
    # an app id by `resources "/spaces/:space_id/apps"`.
    get "/templates", AppController, :templates
    get "/templates/:template_id/preview.jpg", AppController, :template_preview
    post "/templates/:template_id/deploy", AppController, :deploy_template
    get "/spaces/:space_id/apps/:id/thumbnail.jpg", AppController, :thumbnail
    get "/spaces/:space_id/apps/import", AppController, :import_form
    post "/spaces/:space_id/apps/import", AppController, :import_app
    post "/spaces/:space_id/apps/:id/code", AppController, :save_code
    # --- end workspace/builder routes ---

    resources "/spaces", SpaceController
    resources "/spaces/:space_id/apps", AppController
    post "/spaces/:space_id/apps/:id/deploy", AppController, :deploy
    post "/spaces/:space_id/apps/:id/builder", BuilderController, :create
    get "/spaces/:space_id/apps/:id/builder/status", BuilderController, :status
    post "/spaces/:space_id/apps/:id/builder/:run_id/approve", BuilderController, :approve_plan
    post "/spaces/:space_id/apps/:id/builder/:run_id/confirm", BuilderController, :confirm_deploy
    post "/settings/ai", DashboardController, :update_ai_settings
    post "/settings/ai/test", DashboardController, :test_ai_connection
    post "/spaces/:space_id/apps/:id/versions/:version_id/deploy", AppController, :deploy_version

    # --- platform gaps (search/secrets/export/backups/audit/system) ---
    get "/search", PlatformController, :search
    get "/settings/secrets", PlatformController, :secrets_hub
    get "/settings/backups", PlatformController, :backups
    post "/settings/backups", PlatformController, :create_backup
    get "/settings/backups/:name/download", PlatformController, :download_backup
    get "/settings/audit", PlatformController, :audit
    get "/settings/system", PlatformController, :system
    get "/spaces/:space_id/apps/:id/secrets", PlatformController, :app_secrets
    post "/spaces/:space_id/apps/:id/secrets", PlatformController, :put_secret

    post "/spaces/:space_id/apps/:id/secrets/:secret_id/delete",
         PlatformController,
         :delete_secret

    get "/spaces/:space_id/apps/:id/export", PlatformController, :export_app
    # --- end platform gaps ---
  end

  scope "/", SpacesteadWeb do
    pipe_through :gateway

    post "/apps/:space_id/:app_id/actions", GatewayController, :actions
    get "/apps/:space_id/:app_id/*path", GatewayController, :serve
  end

  scope "/admin", SpacesteadWeb do
    pipe_through [:browser, :authenticated, :admin]

    get "/", AdminController, :index
    post "/invites", AdminController, :create_invite
    post "/invites/:id/revoke", AdminController, :revoke_invite
  end

  # Other scopes may use custom stacks.
  # scope "/api", SpacesteadWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard in development
  if Application.compile_env(:spacestead, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SpacesteadWeb.Telemetry
    end
  end
end
