defmodule SanehRoiRosWeb.Router do
  use SanehRoiRosWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SanehRoiRosWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # รับออเดอร์ — every role.
  scope "/", SanehRoiRosWeb do
    pipe_through :browser

    live_session :orders,
      on_mount: [
        {SanehRoiRosWeb.StaffAccess, :orders},
        SanehRoiRosWeb.Toast,
        SanehRoiRosWeb.MainNav
      ] do
      live "/", OrderLive.Tables, :index
      live "/tables/:number", OrderLive.Summary, :show
      live "/tables/:number/pay", OrderLive.Pay, :pay
      live "/tables/:number/menu", OrderLive.Menu, :menu
      live "/tables/:number/menu/:item_id", OrderLive.Menu, :item
      live "/tables/:number/lines/:line_id/edit", OrderLive.Menu, :edit_line
    end
  end

  # จัดการเมนู — managers and the owner only.
  scope "/", SanehRoiRosWeb do
    pipe_through :browser

    live_session :menu,
      on_mount: [
        {SanehRoiRosWeb.StaffAccess, :menu},
        SanehRoiRosWeb.Toast,
        SanehRoiRosWeb.MainNav
      ] do
      live "/menu", MenuLive.Index, :index
      live "/menu/new", MenuLive.Form, :new
      live "/menu/:id/edit", MenuLive.Form, :edit
    end
  end

  # Interactive gallery of the SanehRoiRosUI components (dev and test only).
  if Application.compile_env(:saneh_roi_ros, :ui_gallery, false) do
    scope "/dev", SanehRoiRosWeb do
      pipe_through :browser

      live "/ui", UIGalleryLive
    end
  end

  # MCP server for AI assistants (Streamable HTTP). Read-only tools; there is
  # no staff login yet, so it is as open as the rest of the app.
  scope "/mcp" do
    forward "/", Anubis.Server.Transport.StreamableHTTP.Plug, server: SanehRoiRosWeb.MCP.Server
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:saneh_roi_ros, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SanehRoiRosWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
