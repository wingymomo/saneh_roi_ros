defmodule SanehRoiRosWeb.OrderLive.Tables do
  @moduledoc """
  รับออเดอร์ (0, 0-t1, 0-t2): the table plan, the app's home page. Right after
  an order is sent, the table is highlighted and a banner shows its queue
  number; right after a table pays, a banner says it is closed and free.

  Arriving from a send also prints the round's kitchen ticket, off this
  process — rendering forks `pango-view` per line and the write waits on the
  printer — so the banner shows at once. When the ticket does not come out,
  a banner that stays until it is answered says so, with พิมพ์ใหม่ to try
  again: the round is saved and has its queue number either way.
  """
  use SanehRoiRosWeb, :live_view

  require Logger

  alias SanehRoiRos.Orders
  alias SanehRoiRos.Printing
  alias SanehRoiRosWeb.Toast

  @banner_ms 3000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Orders.subscribe()

    {:ok,
     socket
     |> assign(:page_title, "รับออเดอร์")
     |> assign(:print, nil)
     |> assign_sent()
     |> assign_paid()
     |> load_tables()}
  end

  # The summary page passes "<table>:<queue>:<round id>" after sending to the
  # kitchen. The ticket prints from the connected mount only, so it prints once.
  defp assign_sent(socket) do
    case parse_sent(Phoenix.Flash.get(socket.assigns.flash, :sent)) do
      nil ->
        assign(socket, :sent, nil)

      # Kept until the connected mount, which hides the banner later and
      # prints the ticket.
      sent ->
        if connected?(socket) do
          Process.send_after(self(), :clear_sent, @banner_ms)
          socket |> clear_flash(:sent) |> assign(:sent, sent) |> print_ticket(sent)
        else
          assign(socket, :sent, sent)
        end
    end
  end

  # A shop with no printer is not an error to report: there is simply no
  # ticket to talk about.
  defp print_ticket(socket, %{round_id: round_id} = sent) when is_integer(round_id) do
    if Printing.available?() do
      socket
      |> assign(:print, Map.put(sent, :status, :printing))
      |> start_async(:print, fn -> Printing.print_round(round_id) end)
    else
      socket
    end
  end

  defp print_ticket(socket, _sent), do: socket

  # The pay page passes "<table>:<total>" after closing a table.
  defp assign_paid(socket) do
    case parse_paid(Phoenix.Flash.get(socket.assigns.flash, :paid)) do
      nil ->
        assign(socket, :paid, nil)

      # Kept until the connected mount, which starts the timer that hides it.
      paid ->
        if connected?(socket) do
          Process.send_after(self(), :clear_paid, @banner_ms)
          socket |> clear_flash(:paid) |> assign(:paid, paid)
        else
          assign(socket, :paid, paid)
        end
    end
  end

  defp parse_paid(nil), do: nil

  defp parse_paid(value) do
    [table, total] = String.split(value, ":")
    %{table: String.to_integer(table), total: String.to_integer(total)}
  end

  defp parse_sent(nil), do: nil

  defp parse_sent(value) do
    {table, queue, round_id} =
      case String.split(value, ":") do
        [table, queue, round_id] -> {table, queue, String.to_integer(round_id)}
        [table, queue] -> {table, queue, nil}
      end

    %{table: String.to_integer(table), queue: String.to_integer(queue), round_id: round_id}
  end

  defp load_tables(socket) do
    tables = Orders.floor_plan()
    busy = Enum.count(tables, &(&1.queues != []))

    socket
    |> assign(:busy_count, busy)
    |> assign(:free_count, length(tables) - busy)
    |> stream(:tables, tables, reset: true)
  end

  @impl true
  def handle_event("soon", %{"feature" => feature}, socket) do
    {:noreply, Toast.put(socket, "#{feature} ยังไม่เปิดใช้งาน")}
  end

  def handle_event("reprint", _params, socket) do
    case socket.assigns.print do
      # The banner stays up, its button busy, until the retry is answered.
      %{status: {:failed, message}} = print ->
        {:noreply,
         socket
         |> print_ticket(print)
         |> update(:print, &Map.put(&1, :status, {:retrying, message}))}

      _other ->
        {:noreply, socket}
    end
  end

  # บอกครัวเองแล้ว, or the close button: the staff have it in hand.
  def handle_event("print_dismiss", _params, socket) do
    {:noreply, assign(socket, :print, nil)}
  end

  @impl true
  # Dismissed while a retry was out: the staff told the kitchen themselves.
  def handle_async(:print, _result, %{assigns: %{print: nil}} = socket), do: {:noreply, socket}

  def handle_async(:print, {:ok, result}, socket)
      when result in [:ok, {:ok, :nothing_to_print}] do
    {:noreply, assign(socket, :print, nil)}
  end

  def handle_async(:print, {:ok, {:error, reason}}, socket) do
    Logger.warning("could not print round #{socket.assigns.print.round_id}: #{inspect(reason)}")
    {:noreply, print_failed(socket, Printing.describe_error(reason))}
  end

  # Rendering shells out, so a missing pango-view comes back as a crash rather
  # than as an error tuple. The round is placed either way; only the paper is
  # missing.
  def handle_async(:print, {:exit, reason}, socket) do
    Logger.error("printing round #{socket.assigns.print.round_id} crashed: #{inspect(reason)}")
    {:noreply, print_failed(socket, "วาดใบครัวไม่สำเร็จ")}
  end

  # The failure banner takes the place of the sent banner.
  defp print_failed(socket, message) do
    socket
    |> assign(:sent, nil)
    |> update(:print, &Map.put(&1, :status, {:failed, message}))
  end

  @impl true
  def handle_info(:orders_changed, socket), do: {:noreply, load_tables(socket)}

  def handle_info(:clear_paid, socket), do: {:noreply, assign(socket, :paid, nil)}

  def handle_info(:clear_sent, socket) do
    {:noreply, socket |> assign(:sent, nil) |> load_tables()}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} bare>
      <UI.screen id="order-tables" padded={false} class="pb-[72px] md:pb-0 md:pl-24 lg:pl-56">
        <:top>
          <header class="px-4 pt-3.5 pb-2.5 md:px-6 md:pt-5 lg:px-8">
            <h1 class="text-[22px] leading-tight font-bold">รับออเดอร์</h1>
            <p id="table-status" class="text-[14px] text-text-muted">
              มีลูกค้า {@busy_count} โต๊ะ · ว่าง {@free_count} โต๊ะ
            </p>
          </header>
          <div class="px-4 pb-3.5 md:px-6 lg:px-8">
            <button
              id="takeaway-start"
              type="button"
              aria-disabled="true"
              phx-click="soon"
              phx-value-feature="ซื้อกลับบ้าน"
              class="flex h-14 w-full cursor-pointer items-center justify-center gap-2.5 rounded-xl bg-primary text-[17px] font-bold text-on-primary opacity-55 md:max-w-sm"
            >
              <.icon name="hero-shopping-bag" class="size-[22px]" /> ซื้อกลับบ้าน
            </button>
          </div>
          <div
            id="table-legend"
            class="flex flex-wrap gap-x-3.5 gap-y-1 px-4 text-[13px] text-text-muted md:px-6 lg:px-8"
          >
            <span class="flex items-center gap-1.5">
              <span class="size-3 rounded-[4px] border-[1.5px] border-border-dashed bg-surface" /> ว่าง
            </span>
            <span class="flex items-center gap-1.5">
              <span class="size-3 rounded-[4px] bg-wait-bg" /> มีลูกค้า · #คิวทุกรอบ
            </span>
            <span>ว่างได้เมื่อคิดเงินแล้ว</span>
          </div>
        </:top>

        <.table_grid
          id="tables"
          phx-update="stream"
          class="md:grid-cols-4 md:gap-3 lg:grid-cols-5 xl:grid-cols-6"
        >
          <.table_tile
            :for={{dom_id, table} <- @streams.tables}
            id={dom_id}
            number={table.number}
            queues={table.queues}
            fresh={@sent != nil and @sent.table == table.number}
            navigate={table_path(table)}
          />
        </.table_grid>
      </UI.screen>

      <div
        :if={@sent}
        id="sent-banner"
        role="status"
        class="fixed inset-x-3 bottom-[84px] z-30 mx-auto flex min-h-16 max-w-[366px] items-center gap-3 rounded-xl bg-primary px-4 py-2.5 text-on-primary shadow-bar md:bottom-6 md:left-28 lg:left-60"
      >
        <span class="flex size-9 flex-none items-center justify-center rounded-full bg-primary-tint text-primary">
          <.icon name="hero-check" class="size-[22px]" />
        </span>
        <span class="flex flex-1 flex-col leading-[1.3]">
          <b class="text-[16px]">ส่งครัวแล้ว · โต๊ะ {@sent.table}</b>
          <span class="text-[14px] text-primary-tint">คิว #{@sent.queue}</span>
        </span>
        <b class="flex-none text-[26px]">#{@sent.queue}</b>
      </div>

      <div
        :if={match?(%{status: {state, _}} when state in [:failed, :retrying], @print)}
        id="print-failed"
        role="alert"
        class="fixed inset-x-3 bottom-[84px] z-30 mx-auto flex max-w-[366px] flex-col gap-2.5 rounded-xl border-2 border-danger bg-danger-soft py-3 pr-3 pl-4 text-danger-text shadow-[0_6px_20px_rgba(164,67,44,0.22)] md:bottom-6 md:left-28 lg:left-60"
      >
        <div class="flex items-start gap-3">
          <span class="flex size-9 flex-none items-center justify-center rounded-full bg-danger text-on-primary">
            <.icon name="hero-exclamation-triangle" class="size-[22px]" />
          </span>
          <span class="flex flex-1 flex-col leading-[1.35]">
            <b class="text-[16px]">ส่งครัวแล้ว · โต๊ะ {@print.table} · คิว #{@print.queue}</b>
            <span class="text-[14px]">
              แต่พิมพ์ใบครัวไม่ออก — {elem(@print.status, 1)} แล้วกดพิมพ์ใหม่
            </span>
          </span>
          <button
            id="print-failed-close"
            type="button"
            aria-label="ปิด"
            phx-click="print_dismiss"
            class="flex size-9 flex-none cursor-pointer items-center justify-center rounded-full transition-colors hover:bg-danger/10"
          >
            <.icon name="hero-x-mark" class="size-[18px]" />
          </button>
        </div>
        <div class="flex gap-2">
          <button
            id="reprint"
            type="button"
            phx-click="reprint"
            disabled={elem(@print.status, 0) == :retrying}
            class="h-12 flex-1 cursor-pointer rounded-lg bg-danger text-[16px] font-bold text-on-primary transition hover:brightness-110 active:brightness-95 disabled:cursor-wait disabled:opacity-70"
          >
            {if elem(@print.status, 0) == :retrying, do: "กำลังพิมพ์…", else: "พิมพ์ใหม่"}
          </button>
          <button
            id="print-told-kitchen"
            type="button"
            phx-click="print_dismiss"
            class="h-12 cursor-pointer rounded-lg border-[1.5px] border-[#E7B9A8] bg-surface-white px-3.5 text-[14px] font-semibold transition-colors hover:bg-danger-soft"
          >
            บอกครัวเองแล้ว
          </button>
        </div>
      </div>

      <div
        :if={@paid && !@sent}
        id="paid-banner"
        role="status"
        class="fixed inset-x-3 bottom-[84px] z-30 mx-auto flex min-h-16 max-w-[366px] items-center gap-3 rounded-xl bg-primary px-4 py-2.5 text-on-primary shadow-bar md:bottom-6 md:left-28 lg:left-60"
      >
        <span class="flex size-9 flex-none items-center justify-center rounded-full bg-primary-tint text-primary">
          <.icon name="hero-banknotes" class="size-[22px]" />
        </span>
        <span class="flex flex-1 flex-col leading-[1.3]">
          <b class="text-[16px]">ปิดโต๊ะ {@paid.table} แล้ว · โต๊ะว่าง</b>
          <span class="text-[14px] text-primary-tint">รับเงิน {SanehRoiRosUI.baht(@paid.total)}</span>
        </span>
      </div>

      <.main_nav current={:orders} role={@current_role} />
      <.app_toast toast={@toast} />
    </Layouts.app>
    """
  end

  defp table_path(%{number: number, queues: []}), do: ~p"/tables/#{number}/menu"
  defp table_path(%{number: number}), do: ~p"/tables/#{number}"
end
