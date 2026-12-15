defmodule SanehRoiRosWeb.Features.PaymentTest do
  @moduledoc """
  คิดเงิน journeys in a real browser (phone viewport), from the table's
  summary: cash with change, PromptPay QR for the bill amount, and closing
  the table — which frees it on every device's table plan.

  (`PayTest` covers the basic transfer/cash happy path and the QR image
  loading; these add the change calculation's edges, the QR payload, a
  second device, and the unsent-lines guard.)
  """
  # Not async: every test shares the shop's queue counter for the day.
  use SanehRoiRosWeb.FeatureCase, async: false

  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Orders
  alias SanehRoiRos.Orders.Order
  alias SanehRoiRos.Payments
  alias SanehRoiRos.Repo

  # Table 2: round 1 = 2 × น้ำใส ธรรมดา (50), round 2 = 1 × น้ำใส พิเศษ (60).
  @bill 160

  setup do
    category = Enum.find(Menu.list_categories(), &(&1.name == "ก๋วยเตี๋ยว"))
    bowl = item_fixture(category_id: category.id, name: "น้ำใส")
    [regular, special] = bowl.price_variants
    table = Orders.get_table_by_number!(2)

    {:ok, line} = Orders.add_line(table, bowl, regular.id, %{})
    Orders.change_quantity(table, line.id, 1)
    {:ok, _round1} = Orders.send_to_kitchen(table)
    {:ok, _line} = Orders.add_line(table, bowl, special.id, %{})
    {:ok, _round2} = Orders.send_to_kitchen(table)

    %{table: table, bowl: bowl, order: Orders.get_open_order(table)}
  end

  defp phone_session(session), do: set_viewport(session, phone())

  # From the busy table on the plan, through its summary, to the pay page.
  defp open_pay_from_plan(session) do
    session = session |> phone_session() |> visit_live("/", "order-tables")
    click_centered(session, "#tables-2")
    await_live(session, "order-summary")
    click_centered(session, "#pay-start")
    await_live(session, "pay")
  end

  defp change_label(session) do
    eval_js(session, ~s|return document.querySelector("#cash-change span").textContent.trim()|)
  end

  defp change_amount(session) do
    eval_js(
      session,
      ~s|return document.querySelector("#cash-change b").firstChild.textContent.trim()|
    )
  end

  defp paid_order(order), do: Repo.get!(Order, order.id)

  feature "cash: short shows what is missing, then change; closing frees the table",
          %{session: session, order: order} do
    session = open_pay_from_plan(session)

    assert_has(session, css("#bill-total", text: "#{@bill}"))
    assert_has(session, css("#bill-lines > div", count: 2))
    assert_has(session, css("#pay-method-cash[aria-checked='true']"))
    assert_has(session, css("#pay-close[disabled]"))

    # 100 for a 160 bill: 60 short, cannot close
    fill_in(session, css("#cash_received"), with: "100")
    assert_has(session, css("#cash-change", text: "60"))
    assert change_label(session) == "ยังขาด"
    assert_has(session, css("#pay-close[disabled]"))

    # "1,000" reads as 1000: change 840
    fill_in(session, css("#cash_received"), with: "1,000")
    assert_has(session, css("#cash-change", text: "840"))
    assert change_label(session) == "ทอน"
    assert_has(session, css("#pay-close:not([disabled])"))

    # quick buttons: exact (no change), then 500 (change 340)
    click_centered(session, "#quick-exact")
    assert_has(session, css("#quick-exact[aria-pressed='true']"))
    eventually(fn -> change_amount(session) == "0" end)

    click_centered(session, "#quick-500")
    assert_has(session, css("#quick-500[aria-pressed='true']"))
    assert_has(session, css("#cash-change", text: "340"))

    click_centered(session, "#pay-close")
    await_live(session, "order-tables")

    assert_has(session, css("#paid-banner", text: "#{@bill}"))
    assert_has(session, css("#tables-2[href='/tables/2/menu']:not([data-busy])"))

    assert %{status: "paid", payment_method: :cash, paid_total: @bill, received: 500} =
             paid_order(order)

    # the free table starts a fresh order
    click_centered(session, "#tables-2")
    await_live(session, "order-menu")
    assert_has(session, css("#order-bar", count: 0))
  end

  @sessions 2
  feature "PromptPay QR carries the bill amount; closing frees the table on another device",
          %{sessions: [cashier, other_device], order: order} do
    # another device watches the table plan
    other_device = other_device |> phone_session() |> visit_live("/", "order-tables")
    assert_has(other_device, css("#tables-2[data-busy]"))

    cashier = open_pay_from_plan(cashier)
    click_centered(cashier, "#pay-method-promptpay")
    assert_has(cashier, css("#pay-method-promptpay[aria-checked='true']"))
    assert_has(cashier, css("#cash-panel", count: 0))

    # the QR encodes this bill's amount (EMVCo tag 54 = "160.00")
    assert_has(cashier, css("#pay-qr[data-amount='#{@bill}']"))
    assert_has(cashier, css("#pay-qr-amount", text: "#{@bill}"))
    payload = Payments.qr_payload(Payments.satang(@bill))
    assert payload =~ "5406160.00"

    src = eval_js(cashier, ~s|return document.getElementById("pay-qr").getAttribute("src")|)
    assert src == Payments.qr_data_uri(Payments.satang(@bill))

    # no cash needed for a transfer
    assert_has(cashier, css("#pay-close:not([disabled])"))
    click_centered(cashier, "#pay-close")
    await_live(cashier, "order-tables")
    assert_has(cashier, css("#tables-2:not([data-busy])"))

    assert %{status: "paid", payment_method: :promptpay, paid_total: @bill, received: nil} =
             paid_order(order)

    # the other device's plan frees the table without a reload
    assert_has(other_device, css("#tables-2[href='/tables/2/menu']:not([data-busy])"))
  end

  feature "a table with unsent lines cannot be paid until they are sent",
          %{session: session, table: table, bowl: bowl} do
    [regular | _] = bowl.price_variants
    {:ok, draft} = Orders.add_line(table, bowl, regular.id, %{})

    session = session |> phone_session() |> visit_live("/tables/2", "order-summary")
    assert_has(session, css("button#pay-start[aria-disabled='true']"))

    click_centered(session, "#pay-start")
    assert_has(session, css("[data-toast-id='toast']"))
    assert current_path(session) == "/tables/2"

    # opening the pay page directly goes back to the summary
    session |> visit("/tables/2/pay") |> await_live("order-summary")
    assert current_path(session) == "/tables/2"

    # once sent, the bill includes the new line
    click_centered(session, "#send-to-kitchen")
    await_live(session, "order-tables")
    click_centered(session, "#tables-2")
    await_live(session, "order-summary")
    assert_has(session, css("a#pay-start"))
    click_centered(session, "#pay-start")
    await_live(session, "pay")
    assert_has(session, css("#bill-lines > div", count: 3))
    assert_has(session, css("#bill-total", text: "#{@bill + draft.unit_price}"))
  end
end
