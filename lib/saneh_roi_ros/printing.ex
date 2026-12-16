defmodule SanehRoiRos.Printing do
  @moduledoc """
  Putting a round sent to the kitchen on paper.

  Sending to the kitchen prints its ใบครัว on the shop's thermal printer. The
  printer is a supervised `Escpos.Printer` process, so every screen has one
  name to print to and writes to it are serialised — two staff sending at the
  same moment get two tickets rather than one interleaved mess.

  ## Configuration

      config :saneh_roi_ros, :printer,
        transport: {:usb, vendor_id: 0x0483, product_id: 0x070B, timeout: 30_000},
        font: "Noto Sans Thai",
        cut: :none

  `:transport` is anything `Escpos.Transport` understands — `{:device, path:
  "/dev/usb/lp0"}` prints through the kernel driver instead, `{:tcp, host:
  ..., port: 9100}` prints to a printer on the network, and `:buffer` keeps the
  bytes in memory. `nil` means the shop has no printer: nothing is started and
  `print_round/1` says so instead of failing. `config/runtime.exs` sets it
  from `PRINTER_*` environment variables.

  A USB printer is owned by `root` until a `udev` rule says otherwise, so
  without one connecting fails with `{:error, :access}` — see the README.

  ## The app works without a printer

  No printer configured means nothing is started. A printer that keeps
  crashing (a broken driver, say) is restarted a few times under a supervisor
  of its own, then left down: the rest of the app never goes with it, and
  printing reports `{:error, :no_printer}` from then on. Nothing in this module
  raises or exits into its caller.

  ## A printer that is switched off is not an error

  Connecting happens in the background and retries, so the app boots with the
  printer unplugged and picks it up when it appears. Until then writes come
  straight back as `{:error, :disconnected}`. The round is already saved with
  its queue number either way, and the staff are offered the ticket again
  (0-t2) rather than being made to send twice.
  """

  require Logger

  alias Escpos.Connection
  alias Escpos.Printer
  alias SanehRoiRos.Orders
  alias SanehRoiRos.Printing.KitchenTicket
  alias SanehRoiRos.Printing.Raster

  @printer __MODULE__.Printer
  @supervisor __MODULE__.Supervisor

  # A ticket is a page of raster rather than a page of text, so the call
  # wrapped around the write is raised well clear of the library default.
  @write_timeout 60_000

  @doc """
  The printer's place in the supervision tree, or nothing when the shop has no
  printer configured.
  """
  @spec child_specs() :: [Supervisor.child_spec() | {module(), keyword()}]
  def child_specs do
    case transport() do
      nil ->
        []

      transport ->
        printer = {Printer, name: @printer, transport: transport}

        # Temporary: once the printer's own supervisor gives up, it stays
        # down instead of taking the application's restart budget with it.
        opts = [strategy: :one_for_one, max_restarts: 5, max_seconds: 60, name: @supervisor]

        [
          %{
            id: @supervisor,
            start: {Supervisor, :start_link, [[printer], opts]},
            type: :supervisor,
            restart: :temporary
          }
        ]
    end
  end

  @doc "The transport tickets go out over, or `nil` when there is no printer."
  @spec transport() :: Escpos.Transport.spec() | nil
  def transport, do: config(:transport)

  @doc """
  Whether there is a printer to print to at all.

  Only says that one is configured and running, not that it is switched on.
  """
  @spec available?() :: boolean()
  def available?, do: Process.whereis(@printer) != nil

  @doc """
  Prints the kitchen ticket of the round `round_id`.

  Rendering forks `pango-view` once per printed line and the write waits on
  the printer, so this belongs off the process the staff are watching;
  `SanehRoiRosWeb.OrderLive.Tables` runs it with
  `Phoenix.LiveView.start_async/3`.

  Returns `:ok`, `{:ok, :nothing_to_print}` when the round holds only counter
  items, `{:error, :no_printer}` when the shop has no printer, and whatever
  the transport reported when the printer could not take the ticket.
  """
  @spec print_round(integer()) ::
          :ok
          | {:ok, :nothing_to_print}
          | {:error, :no_printer | :no_round | Escpos.Transport.reason()}
  def print_round(round_id) do
    with printer when is_pid(printer) <- Process.whereis(@printer),
         ticket when is_map(ticket) <- Orders.kitchen_ticket(round_id) do
      if KitchenTicket.printable?(ticket) do
        safely(fn -> Printer.write(printer, ticket(ticket), @write_timeout) end)
      else
        {:ok, :nothing_to_print}
      end
    else
      nil -> if available?(), do: {:error, :no_round}, else: {:error, :no_printer}
    end
  end

  # Drawing the ticket shells out and raises when pango-view is missing, and a
  # call to a printer process that has just died or is stuck exits. Both are
  # a ticket that did not come out, not a reason to crash the caller.
  defp safely(fun) do
    fun.()
  rescue
    error ->
      Logger.error("kitchen ticket could not be drawn: #{Exception.message(error)}")
      {:error, :render}
  catch
    :exit, {:timeout, _call} -> {:error, :timeout}
    :exit, _reason -> {:error, :disconnected}
  end

  @doc "The byte stream the printer is sent for `ticket`."
  @spec ticket(KitchenTicket.ticket()) :: iodata()
  def ticket(ticket), do: KitchenTicket.render(ticket, font: config(:font), cut: cut())

  @doc """
  Prints a short test page, to find out whether the printer is set up without
  sending an order: a line of Thai that only stacks its tone marks when the
  font and shaping are right.

  With the application running the page goes through its printer like a
  ticket does. Without it (`mix printer.test`) the transport is opened for this
  one page, which also reports why a printer could not be reached — `:access`
  or `:no_device` — where the supervised printer would only say
  `:disconnected` and keep trying.
  """
  @spec print_test_page() :: :ok | {:error, :no_printer | Escpos.Transport.reason()}
  def print_test_page do
    case {Process.whereis(@printer), transport()} do
      {nil, nil} ->
        {:error, :no_printer}

      {nil, transport} ->
        safely(fn ->
          page = test_page()
          Connection.run(transport, &Connection.write(&1, page))
        end)

      {printer, _transport} ->
        safely(fn -> Printer.write(printer, test_page(), @write_timeout) end)
    end
  end

  defp test_page do
    font = config(:font)
    shop = Raster.text("เสน่ห์ร้อยรส", font: font, size: 32, bold: true)
    check = Raster.text("ทดสอบการพิมพ์ · ก๋วยเตี๋ยว", font: font, size: 24)

    page =
      Enum.concat([
        Raster.rule(),
        Raster.space(8),
        Raster.compose([{shop, :center}]),
        Raster.space(6),
        Raster.compose([{check, :center}]),
        Raster.space(8),
        Raster.rule()
      ])

    [
      Escpos.Commands.initialize_printer(),
      Raster.to_escpos(page),
      Escpos.Commands.print_and_feed_lines(4)
    ]
  end

  @doc "Why a ticket did not come out, in words for the staff holding the tablet."
  @spec describe_error(term()) :: String.t()
  def describe_error(:no_printer), do: "ยังไม่ได้ตั้งค่าเครื่องพิมพ์ใบครัว"
  def describe_error(:no_round), do: "ไม่พบรอบนี้แล้ว"
  def describe_error(:render), do: "วาดใบครัวไม่สำเร็จ (pango-view)"
  def describe_error(:disconnected), do: "เครื่องพิมพ์ไม่ตอบ — เช็คปลั๊ก / เปิดเครื่อง"
  def describe_error(:no_device), do: "ไม่พบเครื่องพิมพ์ — เช็คสาย USB"
  def describe_error(:access), do: "เครื่องนี้ไม่มีสิทธิ์ใช้เครื่องพิมพ์ (udev)"
  def describe_error(:timeout), do: "เครื่องพิมพ์ช้าเกินไป — เช็คกระดาษ"
  def describe_error({:short_write, _written, _total}), do: "พิมพ์ไม่ครบใบ — เช็คกระดาษ"
  def describe_error(reason), do: "เครื่องพิมพ์ขัดข้อง: #{inspect(reason)}"

  defp cut, do: config(:cut) || :none

  defp config(key), do: :saneh_roi_ros |> Application.get_env(:printer, []) |> Keyword.get(key)
end
