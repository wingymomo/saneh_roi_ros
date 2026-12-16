import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/saneh_roi_ros start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :saneh_roi_ros, SanehRoiRosWeb.Endpoint, server: true
end

# Tests keep the port from config/test.exs (4002 + partition) so the Wallaby test server
# never collides with a running dev server.
if config_env() != :test do
  config :saneh_roi_ros, SanehRoiRosWeb.Endpoint,
    http: [port: String.to_integer(System.get_env("PORT", "4000"))]
end

# bin/bombadil runs the dev server against its own throwaway database, with no
# asset watchers (it builds the assets once before starting).
if config_env() == :dev and System.get_env("BOMBADIL") == "1" do
  config :saneh_roi_ros, SanehRoiRos.Repo, database: "saneh_roi_ros_bombadil"
  config :saneh_roi_ros, SanehRoiRosWeb.Endpoint, watchers: []
  # Bombadil drives the screens, not the paper: no "couldn't print" banner.
  config :saneh_roi_ros, :printer, transport: nil
end

# Where kitchen tickets print. A USB printer is found by the ids `lsusb`
# shows for it, in hex:
#
#     export PRINTER_VENDOR_ID=0483
#     export PRINTER_PRODUCT_ID=070b
#
# One reachable as a character device rather than over libusb points
# PRINTER_DEVICE at it, and one on the network sets PRINTER_HOST (and
# PRINTER_PORT, 9100 by default). With none of them set - or PRINTER=off -
# there is no printer, and sending to the kitchen only shows the queue.
if config_env() != :test and System.get_env("BOMBADIL") != "1" do
  usb_id = fn name ->
    case System.get_env(name) do
      nil ->
        nil

      value ->
        case value |> String.trim() |> String.replace_prefix("0x", "") |> Integer.parse(16) do
          {id, ""} ->
            id

          _other ->
            IO.warn("#{name} must be a USB id in hex, like 0483, not #{inspect(value)}: ignored.")
            nil
        end
    end
  end

  printer_device = System.get_env("PRINTER_DEVICE")
  printer_host = System.get_env("PRINTER_HOST")
  printer_vendor_id = usb_id.("PRINTER_VENDOR_ID")
  printer_product_id = usb_id.("PRINTER_PRODUCT_ID")

  cond do
    System.get_env("PRINTER") == "off" ->
      config :saneh_roi_ros, :printer, transport: nil

    printer_device ->
      config :saneh_roi_ros, :printer, transport: {:device, path: printer_device}

    printer_host ->
      port =
        case Integer.parse(System.get_env("PRINTER_PORT", "9100")) do
          {port, ""} -> port
          _other -> 9100
        end

      config :saneh_roi_ros, :printer, transport: {:tcp, host: printer_host, port: port}

    printer_vendor_id && printer_product_id ->
      config :saneh_roi_ros, :printer,
        transport:
          {:usb, vendor_id: printer_vendor_id, product_id: printer_product_id, timeout: 30_000}

    printer_vendor_id || printer_product_id ->
      IO.warn(
        "PRINTER_VENDOR_ID and PRINTER_PRODUCT_ID go together, but only one is set: no printer."
      )

    true ->
      :ok
  end

  if font = System.get_env("PRINTER_FONT") do
    config :saneh_roi_ros, :printer, font: font
  end

  # How a ticket comes off: partial (the default) leaves a tab holding it on,
  # none is for a printer without a cutter.
  case System.get_env("PRINTER_CUT") do
    nil -> :ok
    "partial" -> config :saneh_roi_ros, :printer, cut: :partial
    "full" -> config :saneh_roi_ros, :printer, cut: :full
    "none" -> config :saneh_roi_ros, :printer, cut: :none
    other -> IO.warn("PRINTER_CUT=#{other} is not partial, full or none: cutting partially")
  end
end

# Where a table's PromptPay transfer goes, as `kind:value`. Either the shop's
# PromptPay id, or the payload text scanned from a QR it already has (a LINE
# Pay box, for example):
#
#     export PROMPTPAY=id:080-123-4567
#     export PROMPTPAY=qr:000201010211...
#
# Scan the box with any QR reader app and paste the text after `qr:`; the app
# does not decode images. A value without an `id:` or `qr:` prefix stops the
# boot, but a `qr:` payload that does not parse only disables the payment QR
# and logs a warning.
#
# Unset, the app still boots: the โอน / QR tab of คิดเงิน says PromptPay is not
# set up and cash payments keep working. In development a value replaces the
# stand-in id in config/dev.exs. Skipped in test: a developer machine often has
# it exported, and it would override the stand-in id in config/test.exs.
if config_env() != :test do
  promptpay =
    case "PROMPTPAY" |> System.get_env("") |> String.trim() do
      "" ->
        nil

      value ->
        case value |> String.split(":", parts: 2) |> Enum.map(&String.trim/1) do
          ["id", id] when id != "" ->
            {:id, id}

          ["qr", qr] when qr != "" ->
            {:qr, qr}

          _other ->
            raise """
            PROMPTPAY must be `id:<phone, national/tax id, or eWallet id>` or
            `qr:<payload text from the shop's QR box>`, for example
            PROMPTPAY=id:080-123-4567.
            """
        end
    end

  if promptpay, do: config(:saneh_roi_ros, promptpay: promptpay)
end

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :saneh_roi_ros, SanehRoiRosWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/saneh_roi_ros_web/router\.ex$"E,
        ~r"lib/saneh_roi_ros_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :saneh_roi_ros, SanehRoiRos.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  config :saneh_roi_ros, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :saneh_roi_ros, SanehRoiRosWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :saneh_roi_ros, SanehRoiRosWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :saneh_roi_ros, SanehRoiRosWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :saneh_roi_ros, SanehRoiRos.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://swoosh.hexdocs.pm/Swoosh.html#module-installation for details.
end
