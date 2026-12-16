defmodule SanehRoiRosWeb.OrderLive.Summary do
  @moduledoc """
  สรุปออเดอร์ (0i-1, 0i-2, 0i-4, 0i-6): the lines still unsent, the rounds
  already sent (newest first), and the button that sends to the kitchen.
  """
  use SanehRoiRosWeb, :live_view

  alias SanehRoiRos.Orders
  alias SanehRoiRos.Orders.OrderItem
  alias SanehRoiRosWeb.Toast

  @shop_utc_offset 7 * 60 * 60
  @pay_blocked "มีรายการยังไม่ส่งครัว · ส่งครัวหรือลบก่อนคิดเงิน"
  @line_gone "รายการที่แก้ถูกส่งครัวหรือลบจากอีกเครื่องแล้ว · ไม่ได้บันทึก"

  @impl true
  def mount(%{"number" => number}, _session, socket) do
    if connected?(socket), do: Orders.subscribe()
    table = Orders.get_table_by_number!(number)

    {:ok,
     socket
     |> assign(:page_title, "สรุปออเดอร์ โต๊ะ #{table.number}")
     |> assign(:table, table)
     |> flash_toast(:pay_blocked, @pay_blocked)
     |> flash_toast(:line_gone, @line_gone)
     |> load_order()}
  end

  # Pages that send the staff back here say why with a flash: the pay page
  # (:pay_blocked, unsent lines) and the edit sheet (:line_gone, the line was
  # sent or removed on another device meanwhile).
  defp flash_toast(socket, key, message) do
    # Read once connected, so the flash outlives the first, static render.
    if connected?(socket) and Phoenix.Flash.get(socket.assigns.flash, key) do
      socket |> clear_flash(key) |> Toast.put(message)
    else
      socket
    end
  end

  defp load_order(socket) do
    order = Orders.get_open_order(socket.assigns.table)
    drafts = Orders.draft_lines(order)
    rounds = sent_rounds(order)
    sent = Enum.flat_map(rounds, & &1.lines)

    socket
    |> assign(:draft_lines, length(drafts))
    |> assign(:draft_bags, Enum.count(drafts, & &1.takeaway))
    |> assign(:order_total, Orders.total(drafts ++ sent))
    |> assign(:round_count, length(rounds))
    |> assign(:total_label, total_label(rounds, drafts))
    |> stream(:rounds, Enum.reverse(rounds), reset: true)
    |> stream(:drafts, drafts, reset: true)
  end

  defp sent_rounds(nil), do: []

  defp sent_rounds(order) do
    order.rounds
    |> Enum.with_index(1)
    |> Enum.map(fn {round, number} ->
      %{
        id: round.id,
        number: number,
        queue_no: round.queue_no,
        sent_at: round.sent_at,
        lines: Orders.round_lines(order, round)
      }
    end)
  end

  defp total_label([], _drafts), do: "รวม"

  defp total_label(rounds, drafts) do
    sent = Enum.map(rounds, &"รอบ #{&1.number}: #{Orders.total(&1.lines)}")
    unsent = if drafts == [], do: [], else: ["รอบ #{length(rounds) + 1}: #{Orders.total(drafts)}"]

    "รวมทั้งโต๊ะ (#{Enum.join(sent ++ unsent, " + ")})"
  end

  @impl true
  def handle_event("step", %{"id" => id, "delta" => delta}, socket) do
    Orders.change_quantity(socket.assigns.table, id, String.to_integer(delta))
    {:noreply, load_order(socket)}
  end

  def handle_event("remove", %{"id" => id, "quantity" => quantity}, socket) do
    Orders.change_quantity(socket.assigns.table, id, -String.to_integer(quantity))
    {:noreply, load_order(socket)}
  end

  def handle_event("toggle_takeaway", %{"id" => id, "on" => on}, socket) do
    Orders.set_takeaway(socket.assigns.table, id, on != "true")
    {:noreply, load_order(socket)}
  end

  def handle_event("send", _params, socket) do
    %{table: table} = socket.assigns
    {:ok, round} = Orders.send_to_kitchen(table)

    # The table plan shows the queue number and prints the round's ticket.
    socket =
      if round,
        do: put_flash(socket, :sent, "#{table.number}:#{round.queue_no}:#{round.id}"),
        else: socket

    {:noreply, push_navigate(socket, to: ~p"/")}
  end

  def handle_event("pay_blocked", _params, socket) do
    {:noreply, Toast.put(socket, @pay_blocked)}
  end

  @impl true
  def handle_info(:orders_changed, socket), do: {:noreply, load_order(socket)}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} bare>
      <UI.screen
        id="order-summary"
        padded={false}
        class="md:pl-24 lg:pl-56"
        content_class={column()}
      >
        <:top>
          <UI.top_bar
            title={"โต๊ะ #{@table.number}"}
            subtitle={subtitle(@round_count)}
            back={back_path(@table, @round_count)}
            class="border-b border-border-soft pb-2"
            inner_class={column()}
          >
            <:actions>
              <UI.button id="order-more" size={:sm} navigate={~p"/tables/#{@table.number}/menu"}>
                + สั่งเพิ่ม
              </UI.button>
            </:actions>
          </UI.top_bar>
        </:top>

        <section :if={@draft_lines > 0} id="draft-section" class="flex flex-col gap-2 pt-1">
          <div class="flex flex-wrap items-center gap-x-2">
            <span class="size-2.5 rounded-full bg-wait-border" />
            <b class="text-[15px]">{draft_title(@round_count)}</b>
            <span class="text-[13px] text-text-muted">
              {draft_caption(@round_count, @draft_lines, @draft_bags)}
            </span>
          </div>
          <div
            id="draft-lines"
            phx-update="stream"
            class="rounded-xl border-[1.5px] border-wait-bg bg-surface-white px-3.5 [&>*:not(:last-child)]:border-b [&>*:not(:last-child)]:border-divider"
          >
            <.draft_line
              :for={{dom_id, line} <- @streams.drafts}
              id={dom_id}
              line={line}
              table={@table}
            />
          </div>
        </section>

        <div id="sent-rounds" phx-update="stream" class="flex flex-col gap-3">
          <article
            :for={{dom_id, round} <- @streams.rounds}
            id={dom_id}
            class="rounded-xl border-[1.5px] border-border-soft bg-surface px-3.5 pt-3 pb-1"
          >
            <div class="flex items-center gap-2.5">
              <b class="text-[30px] leading-none">#{round.queue_no}</b>
              <div class="flex flex-1 flex-col leading-[1.3]">
                <b class="text-[15px]">รอบ {round.number}{if round.number > 1, do: " · สั่งเพิ่ม"}</b>
                <span class="text-[13px] text-text-muted">
                  ส่ง {sent_time(round.sent_at)}{if round.number > 1, do: " · ต่อท้ายคิวรวม"}
                </span>
              </div>
            </div>
            <div class="[&>*:not(:last-child)]:border-b [&>*:not(:last-child)]:border-divider">
              <.sent_line :for={line <- round.lines} line={line} />
            </div>
          </article>
        </div>

        <p
          :if={@draft_lines == 0 and @round_count == 0}
          id="order-empty"
          class="rounded-lg border-[1.5px] border-dashed border-border-dashed px-4 py-8 text-center text-[14px] text-text-muted"
        >
          ยังไม่มีรายการ
        </p>

        <:bottom>
          <UI.footer_bar
            id="summary-footer"
            total={@order_total}
            total_label={@total_label}
            inner_class={column()}
          >
            <div class="flex gap-2.5">
              <.link
                :if={@round_count > 0 and @draft_lines == 0}
                id="pay-start"
                navigate={~p"/tables/#{@table.number}/pay"}
                class="flex h-14 flex-1 items-center justify-center rounded-lg border-[1.5px] border-primary bg-surface text-[16px] font-bold transition-colors hover:bg-surface-white"
              >
                คิดเงิน
              </.link>
              <button
                :if={@round_count > 0 and @draft_lines > 0}
                id="pay-start"
                type="button"
                aria-disabled="true"
                phx-click="pay_blocked"
                class="h-14 flex-1 cursor-pointer rounded-lg border-[1.5px] border-primary bg-surface text-[16px] font-bold opacity-55"
              >
                คิดเงิน
              </button>
              <UI.button
                :if={@draft_lines > 0}
                id="send-to-kitchen"
                variant={:primary}
                phx-click="send"
                phx-disable-with="กำลังส่ง…"
                class="h-14 flex-1 px-2"
              >
                ส่งเข้าครัว · รอบ {@round_count + 1}
              </UI.button>
              <UI.button
                :if={@draft_lines == 0}
                id="order-more-footer"
                variant={:primary}
                navigate={~p"/tables/#{@table.number}/menu"}
                class="h-14 flex-1 px-2"
              >
                + สั่งเพิ่ม{if @round_count > 0, do: "รอบ #{@round_count + 1}"}
              </UI.button>
            </div>
          </UI.footer_bar>
        </:bottom>
      </UI.screen>

      <.main_nav current={:orders} role={@current_role} class="max-md:hidden" />
      <.app_toast toast={@toast} />
    </Layouts.app>
    """
  end

  defp column, do: "mx-auto w-full max-w-3xl"

  defp subtitle(0), do: "ยังไม่ได้ส่งครัว"
  defp subtitle(rounds), do: "ส่งครัวแล้ว #{rounds} รอบ"

  defp back_path(table, 0), do: ~p"/tables/#{table.number}/menu"
  defp back_path(_table, _rounds), do: ~p"/"

  defp draft_title(0), do: "รอบ 1 · ยังไม่ส่งครัว"
  defp draft_title(rounds), do: "รอบ #{rounds + 1} · สั่งเพิ่ม"

  defp draft_caption(0, lines, 0), do: "#{lines} รายการ · แก้ได้ทั้งหมด"
  defp draft_caption(0, lines, bags), do: "#{lines} รายการ · ใส่ถุง #{bags}"
  defp draft_caption(_rounds, _lines, _bags), do: "ยังไม่ส่ง · แก้ได้"

  defp sent_time(sent_at) do
    sent_at |> DateTime.add(@shop_utc_offset, :second) |> Calendar.strftime("%H:%M")
  end

  attr :line, OrderItem, required: true

  defp sent_line(assigns) do
    ~H"""
    <div class="flex gap-3 py-2.5">
      <div class="flex min-w-0 flex-1 flex-col gap-[3px]">
        <span class="flex flex-wrap items-center gap-1.5 text-[15.5px] font-semibold text-text-muted">
          {@line.item_name}
          <span :if={@line.quantity > 1}>×{@line.quantity}</span>
          <UI.tag :if={@line.takeaway} variant={:accent}>ใส่ถุง</UI.tag>
        </span>
        <span class="text-[14px] leading-[1.45] text-text-muted">{OrderItem.details(@line)}</span>
        <UI.note_tag :if={@line.note}>หมายเหตุ: {@line.note}</UI.note_tag>
      </div>
      <span class="flex-none text-[16px] font-semibold text-text-muted">{OrderItem.total(@line)}</span>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :line, OrderItem, required: true
  attr :table, :map, required: true

  defp draft_line(assigns) do
    ~H"""
    <div id={@id} class="flex gap-3 py-3">
      <div class="flex min-w-0 flex-1 flex-col gap-[3px]">
        <b class="text-[16px]">{@line.item_name}</b>
        <span class="text-[14px] leading-[1.45] text-text-muted">{OrderItem.details(@line)}</span>
        <UI.note_tag :if={@line.note}>หมายเหตุ: {@line.note}</UI.note_tag>
        <button
          id={"#{@id}-takeaway"}
          type="button"
          aria-pressed={to_string(@line.takeaway)}
          aria-label={"ใส่ถุงกลับบ้าน #{@line.item_name}"}
          phx-click="toggle_takeaway"
          phx-value-id={@line.id}
          phx-value-on={to_string(@line.takeaway)}
          class={[
            "mt-1 flex h-11 cursor-pointer items-center gap-1.5 self-start rounded-full border-[1.5px] px-3 text-[14px] transition-colors",
            if(@line.takeaway,
              do: "border-primary bg-primary font-semibold text-on-primary",
              else: "border-dashed border-border-dashed bg-surface font-medium text-text-muted"
            )
          ]}
        >
          <.icon name="hero-shopping-bag" class="size-4" />
          {if @line.takeaway, do: "ใส่ถุงกลับบ้าน", else: "กินที่ร้าน"}
        </button>
      </div>
      <div class="flex flex-none flex-col items-end gap-1.5">
        <b class="text-[17px]">{OrderItem.total(@line)}</b>
        <UI.stepper
          id={"#{@id}-qty"}
          value={@line.quantity}
          on_change="step"
          params={%{id: @line.id}}
          label={@line.item_name}
        />
        <div class="flex items-center gap-3.5">
          <.link
            :if={@line.menu_item_id}
            id={"#{@id}-edit"}
            navigate={~p"/tables/#{@table.number}/lines/#{@line.id}/edit"}
            class="flex h-11 items-center px-0.5 text-[14px] font-semibold underline"
          >
            แก้ไข
          </.link>
          <button
            id={"#{@id}-remove"}
            type="button"
            aria-label={"ลบ #{@line.item_name}"}
            phx-click="remove"
            phx-value-id={@line.id}
            phx-value-quantity={@line.quantity}
            class="h-11 cursor-pointer px-0.5 text-[14px] font-semibold text-danger underline"
          >
            ลบ
          </button>
        </div>
      </div>
    </div>
    """
  end
end
