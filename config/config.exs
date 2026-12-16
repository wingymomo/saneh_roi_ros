# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :saneh_roi_ros,
  ecto_repos: [SanehRoiRos.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
# Where customers' PromptPay transfers go, as `{kind, value}`: `{:id, id}` for
# the shop's phone number, national/tax id, or eWallet id, or `{:qr, payload}`
# for the payload text of a QR the shop already has, pasted from any QR reader
# app. config/runtime.exs reads it from PROMPTPAY (`id:...` or `qr:...`).
# Without it the โอน / QR tab says PromptPay is not set up; cash still works.
config :saneh_roi_ros, promptpay: nil

# The kitchen printer ใบครัว go out on (see SanehRoiRos.Printing). None by
# default: the app works without one. Which printer it is depends on the
# machine, so config/runtime.exs reads it from the environment (PRINTER_*,
# e.g. in mise.local.toml).
config :saneh_roi_ros, :printer,
  transport: nil,
  font: "Noto Sans Thai",
  cut: :partial

# Errors go to Sentry when SENTRY_DSN is set; without it nothing is sent.
#
# Reports show the lines of code around each frame of a stack trace, read from
# the source that `mix assets.deploy` packages (mix sentry.package_source_code).
# A build that skipped it still reports errors, just without those lines.
config :sentry,
  environment_name: config_env(),
  enable_source_code_context: true,
  root_source_code_paths: [File.cwd!()]

config :saneh_roi_ros, SanehRoiRosWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SanehRoiRosWeb.ErrorHTML, json: SanehRoiRosWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: SanehRoiRos.PubSub,
  live_view: [signing_salt: "aTcdWTYq"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :saneh_roi_ros, SanehRoiRos.Mailer, adapter: Swoosh.Adapters.Local

# Configure bun build, which bundles assets/js. NODE_PATH lets it resolve
# phoenix, phoenix_html and phoenix_live_view from deps and the colocated
# hooks from the build path.
config :saneh_roi_ros, :bun_build,
  args:
    ~w(build js/app.js --target=browser --format=iife --outdir=../priv/static/assets/js --external=/fonts/* --external=/images/*),
  cd: Path.expand("../assets", __DIR__),
  env: %{
    "NODE_PATH" => Enum.join([Path.expand("../deps", __DIR__), Mix.Project.build_path()], ":")
  }

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.5",
  saneh_roi_ros: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
