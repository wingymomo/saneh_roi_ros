defmodule SanehRoiRos.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    SanehRoiRos.Payments.warn_if_invalid()

    # Reports crashes - a LiveView, the printer, any process - to Sentry. Only
    # crashes: plain Logger.error messages stay in the log.
    :logger.add_handler(:sentry_handler, Sentry.LoggerHandler, %{
      config: %{
        capture_metadata: [:request_id],
        rate_limiting: [max_events: 10, interval: 1_000]
      }
    })

    # The kitchen printer joins the tree only when the shop has one, and
    # connects in the background, so a printer that is switched off - or
    # missing altogether - does not hold up the boot.
    children =
      [
        SanehRoiRosWeb.Telemetry,
        SanehRoiRos.Repo,
        {DNSCluster, query: Application.get_env(:saneh_roi_ros, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: SanehRoiRos.PubSub}
      ] ++
        SanehRoiRos.Printing.child_specs() ++
        [
          # The router serves /mcp, so start it even when the endpoint does not
          # listen (tests drive it through Phoenix.ConnTest).
          {SanehRoiRosWeb.MCP.Server, transport: {:streamable_http, start: true}},
          # Start to serve requests, typically the last entry
          SanehRoiRosWeb.Endpoint
        ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: SanehRoiRos.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SanehRoiRosWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
