defmodule SanehRoiRosWeb.KitchenPrintLiveTest do
  # Not async: the printer is one named process, and the queue counter is shared.
  use SanehRoiRosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import SanehRoiRos.MenuFixtures
  import SanehRoiRos.PrintingHelpers

  alias Escpos.Transport.Buffer
  alias SanehRoiRos.Orders

  @moduletag :pango

  setup do
    table = Orders.get_table_by_number!(1)
    item = item_fixture()
    {:ok, _line} = Orders.add_line(table, item, hd(item.price_variants).id, %{})
    %{table: table}
  end

  # Sends the table's lines from the summary and lands on the table plan.
  defp send_to_kitchen(conn) do
    {:ok, summary, _html} = live(conn, ~p"/tables/1")

    {:ok, view, _html} =
      summary |> element("#send-to-kitchen") |> render_click() |> follow_redirect(conn)

    render_async(view, 5_000)
    view
  end

  test "the round's ticket prints when the table plan opens", %{conn: conn} do
    agent = printing_to_memory()

    view = send_to_kitchen(conn)

    assert has_element?(view, "#sent-banner")
    refute has_element?(view, "#print-failed")
    assert <<0x1B, ?@, _rest::binary>> = Buffer.contents(agent)
  end

  test "a shop with no printer only shows the queue", %{conn: conn} do
    view = send_to_kitchen(conn)

    assert has_element?(view, "#sent-banner")
    refute has_element?(view, "#print-failed")
  end

  test "a ticket that does not come out stays on screen until answered",
       %{conn: conn, table: table} do
    printer_switched_off()

    view = send_to_kitchen(conn)
    %{rounds: [round]} = Orders.get_open_order(table)

    assert has_element?(view, "#print-failed", "คิว ##{round.queue_no}")
    refute has_element?(view, "#sent-banner")

    view |> element("#reprint") |> render_click()
    assert has_element?(view, "#reprint[disabled]", "กำลังพิมพ์…")
    render_async(view, 5_000)
    assert has_element?(view, "#reprint:not([disabled])", "พิมพ์ใหม่")

    view |> element("#print-told-kitchen") |> render_click()
    refute has_element?(view, "#print-failed")
  end
end
