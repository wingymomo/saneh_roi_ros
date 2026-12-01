defmodule SanehRoiRosWeb.PayLiveTest do
  # Not async: the shop's queue counter is shared, and some tests rewrite the
  # :promptpay application env.
  use SanehRoiRosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Orders
  alias SanehRoiRos.Payments

  setup do
    categories = Map.new(Menu.list_categories(), &{&1.name, &1})
    noodle = option_group_fixture(%{"name" => "เส้น"})

    egg =
      option_group_fixture(%{
        "name" => "ไข่",
        "multi" => "true",
        "required" => "false",
        "options" => %{"0" => %{"name" => "ไข่", "price_text" => "10"}}
      })

    bowl =
      item_fixture(
        category_id: categories["ก๋วยเตี๋ยว"].id,
        name: "น้ำใส",
        option_group_ids: [noodle.id, egg.id]
      )

    %{bowl: bowl, noodle: noodle, egg: egg, table: Orders.get_table_by_number!(1)}
  end

  defp add_bowl(ctx, extra \\ %{}) do
    [regular | _] = ctx.bowl.price_variants
    picks = Map.merge(%{ctx.noodle.id => %{hd(ctx.noodle.options).id => 1}}, extra)
    {:ok, line} = Orders.add_line(ctx.table, ctx.bowl, regular.id, picks)
    line
  end

  # A 260-baht bill in two rounds: four plain bowls (200), then one with an egg (60).
  defp bill_260(ctx) do
    for _ <- 1..4, do: add_bowl(ctx)
    {:ok, _} = Orders.send_to_kitchen(ctx.table)
    add_bowl(ctx, %{ctx.egg.id => %{hd(ctx.egg.options).id => 1}})
    {:ok, _} = Orders.send_to_kitchen(ctx.table)
    ctx
  end

  defp without_promptpay(_ctx) do
    previous = Application.get_env(:saneh_roi_ros, :promptpay)
    Application.put_env(:saneh_roi_ros, :promptpay, nil)
    on_exit(fn -> Application.put_env(:saneh_roi_ros, :promptpay, previous) end)
  end

  describe "from the summary" do
    test "คิดเงิน opens the bill once everything is sent", %{conn: conn} = ctx do
      bill_260(ctx)

      {:ok, view, _html} = live(conn, ~p"/tables/1")

      assert {:ok, pay, _html} =
               view
               |> element("#pay-start")
               |> render_click()
               |> follow_redirect(conn, ~p"/tables/1/pay")

      assert has_element?(pay, "#bill-total", "260")
    end

    test "unsent lines must be sent or removed first", %{conn: conn} = ctx do
      bill_260(ctx)
      add_bowl(ctx)

      {:ok, view, _html} = live(conn, ~p"/tables/1")

      assert has_element?(view, "#pay-start[aria-disabled='true']")
      view |> element("#pay-start") |> render_click()

      assert has_element?(view, "#toast", "ส่งครัวหรือลบก่อนคิดเงิน")
    end
  end

  describe "the bill" do
    test "lists every sent line with the total, cash first", %{conn: conn} = ctx do
      bill_260(ctx)

      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")

      assert has_element?(view, "#bill-total", "260")
      assert has_element?(view, "#bill-lines", "น้ำใส ×4")
      assert has_element?(view, "#bill-lines", "รอบ 2")
      assert has_element?(view, "#pay-method-cash[aria-pressed='true']")
      assert has_element?(view, "#cash-panel")
      refute has_element?(view, "#pay-qr")
      assert has_element?(view, "#pay-close[disabled]")
    end

    test "a table with unsent lines goes back to its summary", %{conn: conn} = ctx do
      bill_260(ctx)
      add_bowl(ctx)

      assert {:error, {:live_redirect, %{to: "/tables/1"}}} =
               redirect = live(conn, ~p"/tables/1/pay")

      {:ok, summary, _html} = follow_redirect(redirect, conn)
      assert has_element?(summary, "#toast", "ส่งครัวหรือลบก่อนคิดเงิน")
    end

    test "a free table goes back to the table plan", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/tables/1/pay")
    end

    test "leaves for the summary when another device adds a line", %{conn: conn} = ctx do
      bill_260(ctx)
      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")

      add_bowl(ctx)

      assert_redirect(view, ~p"/tables/1")
    end
  end

  describe "cash" do
    test "shows the change for the amount received", %{conn: conn} = ctx do
      bill_260(ctx)
      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")

      view |> element("#quick-500") |> render_click()
      assert has_element?(view, "#quick-500[aria-pressed='true']")
      assert has_element?(view, "#cash-change", "ทอน")
      assert has_element?(view, "#cash-change", "240")
      refute has_element?(view, "#pay-close[disabled]")

      view |> element("#quick-exact") |> render_click()
      assert has_element?(view, "#cash-change", ~r/ทอน\s+0\s+บาท/)

      view |> form("#cash-form", cash: %{received: "1,000"}) |> render_change()
      assert has_element?(view, "#cash-change", "740")
    end

    test "too little cannot close the table", %{conn: conn} = ctx do
      bill_260(ctx)
      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")

      view |> form("#cash-form", cash: %{received: "200"}) |> render_change()

      assert has_element?(view, "#cash-change", "ยังขาด")
      assert has_element?(view, "#cash-change", "60")
      assert has_element?(view, "#pay-close[disabled]")
    end

    test "an absurdly large amount is not accepted", %{conn: conn} = ctx do
      bill_260(ctx)
      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")

      # Past the orders.received integer column, it would crash the update.
      view |> form("#cash-form", cash: %{received: "99999999999"}) |> render_change()

      assert has_element?(view, "#pay-close[disabled]")
      assert render_click(view, "close", %{}) =~ "pay-close"
      assert Orders.get_open_order(ctx.table)
    end

    test "closing frees the table on the plan", %{conn: conn} = ctx do
      bill_260(ctx)
      {:ok, plan, _html} = live(conn, ~p"/")
      assert has_element?(plan, "#tables-1[data-busy]")

      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")
      view |> element("#quick-500") |> render_click()

      {:ok, home, _html} =
        view |> element("#pay-close") |> render_click() |> follow_redirect(conn, ~p"/")

      assert has_element?(home, "#paid-banner", "ปิดโต๊ะ 1 แล้ว")
      assert has_element?(home, "#paid-banner", "260 บาท")
      assert has_element?(plan, "#tables-1[href='/tables/1/menu']:not([data-busy])")
      assert Orders.get_open_order(ctx.table) == nil
      assert has_element?(home, "#tables-1:not([data-busy])")
    end
  end

  describe "transfer" do
    test "shows a PromptPay QR for exactly the bill", %{conn: conn} = ctx do
      bill_260(ctx)
      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")

      view |> element("#pay-method-promptpay") |> render_click()

      qr = Payments.qr_data_uri(26_000)
      assert qr
      assert has_element?(view, "#pay-qr[src='#{qr}'][data-amount='260']")
      assert has_element?(view, "#pay-qr-amount", "260 บาท")
      refute has_element?(view, "#cash-panel")

      view |> element("#pay-close") |> render_click()

      assert_redirect(view, ~p"/")
      assert [%{payment_method: :promptpay, paid_total: 260}] = SanehRoiRos.Repo.all(Orders.Order)
    end
  end

  describe "without PromptPay" do
    setup :without_promptpay

    test "the transfer tab explains it, and cash still works", %{conn: conn} = ctx do
      bill_260(ctx)
      {:ok, view, _html} = live(conn, ~p"/tables/1/pay")

      view |> element("#pay-method-promptpay") |> render_click()

      assert has_element?(view, "#promptpay-unset", "ยังไม่ได้ตั้งค่าพร้อมเพย์")
      refute has_element?(view, "#pay-qr")
      assert has_element?(view, "#pay-close[disabled]")

      view |> element("#pay-method-cash") |> render_click()
      view |> element("#quick-exact") |> render_click()
      view |> element("#pay-close") |> render_click()

      assert_redirect(view, ~p"/")
    end
  end
end
