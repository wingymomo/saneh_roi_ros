defmodule SanehRoiRosWeb.OrderLive.Pay do
  @moduledoc """
  คิดเงิน (0j-1 เงินสด, 0j-2 โอน / QR): the table's bill, how it is paid, and
  the button that takes the money and frees the table.

  Cash shows the change for the amount handed over. A transfer shows a
  PromptPay Thai QR for exactly the bill, or says PromptPay is not set up when
  `PROMPTPAY` is missing (cash still works).

  Only a table whose lines have all gone to the kitchen can pay; one with
  unsent lines is sent back to its summary. Split bills (0j-3) and printing
  the bill are not built yet.
  """
  use SanehRoiRosWeb, :live_view

  alias SanehRoiRos.Orders
  alias SanehRoiRos.Orders.OrderItem
  alias SanehRoiRos.Payments
  alias SanehRoiRosWeb.Toast

  @quick_amounts [300, 500, 1000]

  @impl true
  def mount(%{"number" => number}, _session, socket) do
    if connected?(socket), do: Orders.subscribe()
    table = Orders.get_table_by_number!(number)

    {:ok,
     socket
     |> assign(:page_title, "คิดเงิน โต๊ะ #{table.number}")
     |> assign(:table, table)
     |> assign(:method, :cash)
     |> assign(:received, nil)
     |> assign(:closed?, false)
     |> assign(:promptpay?, Payments.configured?())
     |> load_order()}
  end

  # The bill is read again whenever any order changes, so a line sent or
  # removed on another device shows here, and a table closed elsewhere (or
  # given new unsent lines) leaves this page.
  defp load_order(socket) do
    %{table: table} = socket.assigns
    order = Orders.get_open_order(table)

    cond do
      order == nil or order.rounds == [] ->
        socket
        |> put_flash(:info, "โต๊ะ #{table.number} ไม่มีบิลค้างจ่าย")
        |> push_navigate(to: ~p"/")

      Orders.draft_lines(order) != [] ->
        socket
        |> put_flash(:pay_blocked, "true")
        |> push_navigate(to: ~p"/tables/#{table.number}")

      true ->
        total = Orders.total(order.items)

        socket
        |> assign(:total, total)
        |> assign(:queues, Enum.map(order.rounds, & &1.queue_no))
        |> assign(:qr, Payments.qr_data_uri(Payments.satang(total)))
        |> stream(:lines, bill_lines(order), reset: true)
        |> assign_received(socket.assigns.received)
    end
  end

  defp bill_lines(order) do
    round_numbers = order.rounds |> Enum.with_index(1) |> Map.new(fn {r, n} -> {r.id, n} end)
    Enum.map(order.items, &%{id: &1.id, line: &1, round: round_numbers[&1.round_id]})
  end

  defp assign_received(socket, received) do
    socket
    |> assign(:received, received)
    |> assign(:form, to_form(%{"received" => received && to_string(received)}, as: :cash))
  end

  @impl true
  def handle_event("method", %{"value" => method}, socket) when method in ~w(cash promptpay) do
    {:noreply, assign(socket, :method, String.to_existing_atom(method))}
  end

  def handle_event("quick", %{"amount" => "exact"}, socket) do
    {:noreply, assign_received(socket, socket.assigns.total)}
  end

  def handle_event("quick", %{"amount" => amount}, socket) do
    {:noreply, assign_received(socket, parse_amount(amount))}
  end

  def handle_event("received", %{"cash" => %{"received" => amount}}, socket) do
    {:noreply, assign_received(socket, parse_amount(amount))}
  end

  def handle_event("close", _params, socket) do
    %{table: table, method: method, total: total, received: received} = socket.assigns

    case Orders.pay(table, %{method: method, total: total, received: received}) do
      {:ok, _order} ->
        {:noreply,
         socket
         |> assign(:closed?, true)
         |> put_flash(:paid, "#{table.number}:#{total}")
         |> push_navigate(to: ~p"/")}

      {:error, :not_enough} ->
        {:noreply, Toast.put(socket, "รับเงินยังไม่พอ")}

      {:error, :total_changed} ->
        {:noreply, socket |> load_order() |> Toast.put("ยอดเปลี่ยน · ตรวจยอดใหม่อีกครั้ง")}

      {:error, _closed_or_unsent} ->
        {:noreply, load_order(socket)}
    end
  end

  @impl true
  # Once this page has closed the table it is on its way to the plan; its own
  # broadcast must not send it elsewhere.
  def handle_info(:orders_changed, %{assigns: %{closed?: true}} = socket), do: {:noreply, socket}
  def handle_info(:orders_changed, socket), do: {:noreply, load_order(socket)}

  # Digits only, so "1,000" or "500 บาท" still read as an amount. Anything
  # past @max_received is a typo, and would overflow orders.received.
  @max_received 1_000_000

  defp parse_amount(text) do
    case Integer.parse(String.replace(text, ~r/\D/u, "")) do
      {amount, ""} when amount <= @max_received -> amount
      _ -> nil
    end
  end

  defp can_close?(%{method: :cash, received: received, total: total}),
    do: is_integer(received) and received >= total

  defp can_close?(%{method: :promptpay, promptpay?: configured?}), do: configured?

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:quick_amounts, @quick_amounts)
      |> assign(:can_close?, can_close?(assigns))

    ~H"""
    <Layouts.app flash={@flash} bare>
      <UI.screen
        id="pay"
        padded={false}
        class="md:pl-24 lg:pl-56"
        content_class={[column(), "gap-3.5 lg:grid lg:grid-cols-2 lg:items-start lg:gap-6"]}
      >
        <:top>
          <UI.top_bar
            title={"คิดเงิน · โต๊ะ #{@table.number}"}
            subtitle={subtitle(@queues)}
            size={:xl}
            back={~p"/tables/#{@table.number}"}
            class="border-b border-border-soft pb-2"
            inner_class={column()}
          />
        </:top>

        <section
          id="bill"
          class="rounded-xl border-[1.5px] border-border-soft bg-surface px-3.5 pt-1 pb-2.5"
        >
          <div
            id="bill-lines"
            phx-update="stream"
            class="[&>*]:border-b [&>*]:border-divider"
          >
            <div :for={{dom_id, row} <- @streams.lines} id={dom_id} class="flex gap-2.5 py-2">
              <div class="flex min-w-0 flex-1 flex-col leading-[1.3]">
                <span class="text-[15px] font-semibold">
                  {row.line.item_name}<span :if={row.line.quantity > 1}> ×{row.line.quantity}</span>
                </span>
                <span class="text-[13px] text-text-muted">{line_caption(row)}</span>
              </div>
              <span class="flex-none text-[15px] font-semibold">{OrderItem.total(row.line)}</span>
            </div>
          </div>
          <div class="flex items-baseline justify-between pt-2.5">
            <span class="text-[16px] font-bold">รวม</span>
            <b id="bill-total" class="text-[30px] leading-tight">
              {@total} <span class="text-[15px]">บาท</span>
            </b>
          </div>
        </section>

        <div class="flex flex-col gap-3.5">
          <UI.segment
            id="pay-method"
            aria-label="วิธีจ่าย"
            options={[{"cash", "เงินสด"}, {"promptpay", "โอน / QR"}]}
            value={@method}
            on_select="method"
            class="rounded-[14px] [&>button]:h-12 [&>button]:text-[16px]"
          />

          <section :if={@method == :cash} id="cash-panel" class="flex flex-col gap-2">
            <span class="text-[15px] font-bold">รับเงินมา</span>
            <div class="grid grid-cols-4 gap-2">
              <.quick_button id="quick-exact" amount="exact" selected={@received == @total}>
                พอดี
              </.quick_button>
              <.quick_button
                :for={amount <- @quick_amounts}
                id={"quick-#{amount}"}
                amount={amount}
                selected={@received == amount and amount != @total}
              >
                {amount}
              </.quick_button>
            </div>
            <.form for={@form} id="cash-form" phx-change="received" phx-submit="received">
              <UI.input
                field={@form[:received]}
                type="text"
                inputmode="numeric"
                autocomplete="off"
                placeholder="จำนวนเงินที่รับ"
                aria-label="จำนวนเงินที่รับ"
                phx-debounce="150"
                class="[&_input]:h-[52px] [&_input]:text-right [&_input]:text-[20px] [&_input]:font-bold"
              />
            </.form>
            <div
              id="cash-change"
              class={[
                "flex items-baseline justify-between rounded-md px-3.5 py-2.5 transition-colors",
                if(short?(@received, @total), do: "bg-note-bg text-danger", else: "bg-primary-tint")
              ]}
            >
              <span class="text-[16px] font-bold">
                {if short?(@received, @total), do: "ยังขาด", else: "ทอน"}
              </span>
              <b class="text-[30px] leading-tight">
                {change_text(@received, @total)} <span class="text-[15px]">บาท</span>
              </b>
            </div>
          </section>

          <section
            :if={@method == :promptpay && @qr}
            id="transfer-panel"
            class="flex flex-col items-center gap-2 rounded-[14px] border-[1.5px] border-border-soft bg-surface-white p-3.5"
          >
            <span class="text-[14px] font-bold text-text-muted">ให้ลูกค้าสแกนจ่าย · พร้อมเพย์</span>
            <img
              id="pay-qr"
              src={@qr}
              alt={"QR พร้อมเพย์ #{@total} บาท"}
              data-amount={@total}
              class="w-full max-w-[220px] rounded-[8px] border border-border-soft md:max-w-[260px]"
            />
            <b id="pay-qr-amount" class="text-[26px]">{@total} บาท</b>
            <span class="text-[13px] text-text-muted">QR ใส่ยอดให้แล้ว · ลูกค้าไม่ต้องพิมพ์ยอดเอง</span>
          </section>

          <UI.hint :if={@method == :promptpay && !@qr} id="promptpay-unset">
            <b class="block text-[15px] text-primary">ยังไม่ได้ตั้งค่าพร้อมเพย์</b>
            ร้านยังไม่ได้ใส่เบอร์หรือ QR พร้อมเพย์ จึงสร้าง QR รับโอนไม่ได้
            ให้เจ้าของร้านตั้งค่า <code>PROMPTPAY</code> ก่อน · ระหว่างนี้รับเงินสดได้ตามปกติ
          </UI.hint>
        </div>

        <:bottom>
          <UI.footer_bar id="pay-footer" inner_class={column()}>
            <UI.button
              id="pay-close"
              variant={:primary}
              phx-click="close"
              phx-disable-with="กำลังปิดโต๊ะ…"
              disabled={!@can_close?}
              block
              class="h-14 text-[17px]"
            >
              รับเงินแล้ว · ปิดโต๊ะ
            </UI.button>
          </UI.footer_bar>
        </:bottom>
      </UI.screen>

      <.main_nav current={:orders} role={@current_role} class="max-md:hidden" />
      <.app_toast toast={@toast} />
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :amount, :any, required: true
  attr :selected, :boolean, default: false
  slot :inner_block, required: true

  defp quick_button(assigns) do
    ~H"""
    <button
      id={@id}
      type="button"
      phx-click="quick"
      phx-value-amount={@amount}
      aria-pressed={to_string(@selected)}
      class={[
        "h-[52px] cursor-pointer rounded-md bg-surface text-[17px] font-bold transition-[border-color,background-color,transform] duration-150 active:scale-[0.97]",
        if(@selected,
          do: "border-2 border-primary bg-surface-white",
          else: "border-[1.5px] border-border hover:border-primary"
        )
      ]}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end

  defp column, do: "mx-auto w-full max-w-3xl lg:max-w-5xl"

  defp subtitle(queues) do
    "#{length(queues)} รอบ (คิว #{Enum.map_join(queues, ", ", &"##{&1}")})"
  end

  defp line_caption(%{line: line, round: round}) do
    details = OrderItem.details(line)
    round = if round > 1, do: "รอบ #{round}"
    takeaway = if line.takeaway, do: "ใส่ถุง"

    [details, takeaway, round] |> Enum.reject(&(&1 in [nil, ""])) |> Enum.join(" · ")
  end

  defp short?(received, total), do: is_integer(received) and received < total

  defp change_text(nil, _total), do: "–"
  defp change_text(received, total), do: abs(received - total)
end
