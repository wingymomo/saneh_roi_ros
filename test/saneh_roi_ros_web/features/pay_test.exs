defmodule SanehRoiRosWeb.Features.PayTest do
  @moduledoc """
  คิดเงิน in a real browser: the segment sends the chosen option as `value`, the
  QR image actually loads, and closing the table frees it on the plan.
  """
  use SanehRoiRosWeb.FeatureCase, async: false

  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Orders

  setup do
    category = Enum.find(Menu.list_categories(), &(&1.name == "ก๋วยเตี๋ยว"))
    bowl = item_fixture(category_id: category.id, name: "น้ำใส")
    [regular | _] = bowl.price_variants
    table = Orders.get_table_by_number!(3)

    {:ok, line} = Orders.add_line(table, bowl, regular.id, %{})
    Orders.change_quantity(table, line.id, 4)
    {:ok, _round} = Orders.send_to_kitchen(table)

    :ok
  end

  defp open_pay(session, width, height) do
    session
    |> resize_window(width, height)
    |> visit("/tables/3/pay")
    |> assert_has(css("#pay.phx-connected, .phx-connected #pay"))
  end

  defp qr_loaded?(session) do
    eval_js(session, """
    const img = document.getElementById("pay-qr");
    return !!img && img.complete && img.naturalWidth > 0;
    """)
  end

  feature "pay by transfer, then by cash, and the table is free", %{session: session} do
    session = open_pay(session, 390, 844)
    assert_has(session, css("#bill-total", text: "250"))

    click_centered(session, "#pay-method-promptpay")
    assert_has(session, css("#pay-method-promptpay[aria-checked='true']"))
    assert_has(session, css("#pay-qr[data-amount='250']"))
    assert eventually(fn -> qr_loaded?(session) end)
    take_screenshot(session, name: "pay_transfer_phone")

    click_centered(session, "#pay-method-cash")
    click_centered(session, "#quick-500")
    assert_has(session, css("#cash-change", text: "250"))
    take_screenshot(session, name: "pay_cash_phone")

    click_centered(session, "#pay-close")

    session
    |> assert_has(css("#order-tables"))
    |> assert_has(css("#tables-3:not([data-busy])"))
    |> assert_has(css("#paid-banner", text: "ปิดโต๊ะ 3 แล้ว"))
    |> take_screenshot(name: "pay_closed_phone")
  end

  feature "uses the width of a desktop screen", %{session: session} do
    session = open_pay(session, 1280, 900)

    bill =
      eval_js(session, ~s|return document.getElementById("bill").getBoundingClientRect().width|)

    assert bill > 420

    click_centered(session, "#pay-method-promptpay")
    assert eventually(fn -> qr_loaded?(session) end)
    take_screenshot(session, name: "pay_transfer_desktop")
  end
end
