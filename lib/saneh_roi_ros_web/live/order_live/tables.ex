defmodule SanehRoiRosWeb.OrderLive.Tables do
  @moduledoc """
  รับออเดอร์ (0, 0-t1): the table plan, the app's home page. Right after an
  order is sent, the table is highlighted and a banner shows its queue number;
  right after a table pays, a banner says it is closed and free.
  """
  use SanehRoiRosWeb, :live_view

  alias SanehRoiRos.Orders
  alias SanehRoiRosWeb.Toast

  @banner_ms 3000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Orders.subscribe()

    {:ok,
     socket
     |> assign(:page_title, "รับออเดอร์")
     |> assign_sent()
     |> assign_paid()
     |> load_tables()}
  end

  # The summary page passes "<table>:<queue>" after sending to the kitchen.
  defp assign_sent(socket) do
    case parse_sent(Phoenix.Flash.get(socket.assigns.flash, :sent)) do
      nil ->
        assign(socket, :sent, nil)

      sent ->
        if connected?(socket), do: Process.send_after(self(), :clear_sent, @banner_ms)
        socket |> clear_flash(:sent) |> assign(:sent, sent)
    end
  end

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
    [table, queue] = String.split(value, ":")
    %{table: String.to_integer(table), queue: String.to_integer(queue)}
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
