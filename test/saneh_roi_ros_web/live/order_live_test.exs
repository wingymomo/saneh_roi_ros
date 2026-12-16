defmodule SanehRoiRosWeb.OrderLiveTest do
  # Not async: every test shares the shop's queue counter for the day.
  use SanehRoiRosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Orders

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

    %{
      categories: categories,
      bowl: bowl,
      noodle: noodle,
      egg: egg,
      table: Orders.get_table_by_number!(1)
    }
  end

  defp small_noodle(ctx), do: %{ctx.noodle.id => %{hd(ctx.noodle.options).id => 1}}

  defp add_bowl(ctx) do
    [regular | _] = ctx.bowl.price_variants
    {:ok, line} = Orders.add_line(ctx.table, ctx.bowl, regular.id, small_noodle(ctx))
    line
  end

  describe "table plan" do
    test "every role can open it, with the free tables going to the menu", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"staff_role" => "staff"})
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#tables-1[href='/tables/1/menu']:not([data-busy])")
      assert has_element?(view, "#tables-15")
    end

    test "a table with a sent round shows its queue and opens the summary", %{conn: conn} = ctx do
      add_bowl(ctx)
      {:ok, round} = Orders.send_to_kitchen(ctx.table)

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#tables-1[href='/tables/1'][data-busy]")
      assert has_element?(view, "#tables-1 [data-role='queues']", "##{round.queue_no}")
    end

    test "updates when another device sends an order", %{conn: conn} = ctx do
      {:ok, view, _html} = live(conn, ~p"/")

      add_bowl(ctx)
      Orders.send_to_kitchen(ctx.table)

      assert has_element?(view, "#tables-1[data-busy]")
    end
  end

  describe "menu" do
    test "a sold-out item is grey and cannot be opened", %{conn: conn} = ctx do
      {:ok, _item} = Menu.set_sold_out(ctx.bowl, true)

      {:ok, view, _html} = live(conn, ~p"/tables/1/menu")

      assert has_element?(view, "#entries-#{ctx.bowl.id}[data-sold-out]")
      refute has_element?(view, "a#entries-#{ctx.bowl.id}")
    end

    test "opening a sold-out item directly goes back to the menu", %{conn: conn} = ctx do
      {:ok, _item} = Menu.set_sold_out(ctx.bowl, true)

      {:ok, view, html} = live(conn, ~p"/tables/1/menu/#{ctx.bowl.id}")

      # The static render shows the item's category, not a redirect, so the
      # connected one can still say why the sheet did not open.
      refute html =~ ~s(id="add-line")
      assert has_element?(view, "#toast", "#{ctx.bowl.name} หมดวันนี้")
      refute has_element?(view, "#add-line")
      assert has_element?(view, "#entries-#{ctx.bowl.id}[data-sold-out]")
    end

    test "a required multi-choice group says it is required", %{conn: conn} = ctx do
      toppings =
        option_group_fixture(%{
          "name" => "ท็อปปิ้ง",
          "multi" => "true",
          "required" => "true",
          "options" => %{"0" => %{"name" => "หมูกรอบ"}, "1" => %{"name" => "ลูกชิ้น"}}
        })

      extra_egg =
        option_group_fixture(%{
          "name" => "ไข่เพิ่ม",
          "multi" => "true",
          "required" => "true",
          "options" => %{"0" => %{"name" => "ไข่", "price_text" => "10"}}
        })

      item =
        item_fixture(
          category_id: ctx.categories["ก๋วยเตี๋ยว"].id,
          name: "แห้ง",
          option_group_ids: [toppings.id, extra_egg.id]
        )

      {:ok, view, _html} = live(conn, ~p"/tables/1/menu/#{item.id}")

      assert has_element?(view, "#section-group-#{toppings.id}", "ต้องเลือกอย่างน้อย 1")
      assert has_element?(view, "#section-group-#{extra_egg.id}", "ต้องใส่อย่างน้อย 1")
      refute has_element?(view, "#section-group-#{extra_egg.id}", "ไม่กด = ไม่ใส่")

      # An optional add-on keeps its old caption.
      {:ok, view, _html} = live(conn, ~p"/tables/1/menu/#{ctx.bowl.id}")
      assert has_element?(view, "#section-group-#{ctx.egg.id}", "ไม่กด = ไม่ใส่")
    end

    test "drinks have steppers grouped by section", %{conn: conn} = ctx do
      drink =
        item_fixture(
          category_id: ctx.categories["เครื่องดื่ม"].id,
          name: "ชาไทย",
          drink_group: "น้ำชง",
          price_variants: %{
            "0" => %{"name" => "ขวด", "price" => "20"},
            "1" => %{"name" => "แก้ว", "price" => "25"}
          }
        )

      [bottle, _glass] = drink.price_variants
      stepper = "#entries-#{drink.id}-#{bottle.id}"

      {:ok, view, _html} =
        live(conn, ~p"/tables/1/menu?#{[category: ctx.categories["เครื่องดื่ม"].id]}")

      assert has_element?(view, "h2", "น้ำชง")
      assert has_element?(view, "#entries-brewed-columns", "ขวด")

      view |> element("#{stepper}-plus") |> render_click()
      view |> element("#{stepper}-plus") |> render_click()
      assert has_element?(view, "#{stepper}-value", "2")
      assert has_element?(view, "#order-bar-total", "40")

      view |> element("#{stepper}-minus") |> render_click()
      assert has_element?(view, "#{stepper}-value", "1")
    end

    test "each snack price has its own counter row", %{conn: conn} = ctx do
      snack =
        item_fixture(
          category_id: ctx.categories["ขนมถุง"].id,
          name: "ขนมถุง",
          price_variants: %{
            "0" => %{"name" => "ถุงเล็ก", "price" => "30"},
            "1" => %{"name" => "ถุงใหญ่", "price" => "35"}
          }
        )

      [small, _big] = snack.price_variants
      counter = "#entries-#{snack.id}-#{small.id}-qty"

      {:ok, view, _html} =
        live(conn, ~p"/tables/1/menu?#{[category: ctx.categories["ขนมถุง"].id]}")

      assert has_element?(view, "#entries-#{snack.id}-#{small.id}", "ขนมถุง 30 บาท")

      view |> element("#{counter}-plus") |> render_click()
      assert has_element?(view, "#order-bar-total", "30")

      view |> element("#{counter}-minus") |> render_click()
      refute has_element?(view, "#order-bar")
    end

    test "a price button adds one tap and can be undone", %{conn: conn} = ctx do
      extra =
        item_fixture(
          category_id: ctx.categories["เพิ่มเติม"].id,
          name: "ลูกชิ้นลวก",
          price_variants: %{
            "0" => %{"name" => "30", "price" => "30"},
            "1" => %{"name" => "40", "price" => "40"}
          }
        )

      [small, _big] = extra.price_variants

      {:ok, view, _html} =
        live(conn, ~p"/tables/1/menu?#{[category: ctx.categories["เพิ่มเติม"].id]}")

      view |> element("#entries-#{extra.id}-#{small.id}") |> render_click()
      assert has_element?(view, "#order-bar-total", "30")

      view |> element("#toast-action") |> render_click()
      refute has_element?(view, "#order-bar")
    end
  end

  describe "options" do
    test "a required group must be chosen, and the price follows the choices",
         %{conn: conn} = ctx do
      [egg] = ctx.egg.options
      noodle = hd(ctx.noodle.options)

      {:ok, view, _html} = live(conn, ~p"/tables/1/menu/#{ctx.bowl.id}")

      assert has_element?(view, "#add-line[disabled]", "เลือกเส้นก่อน")

      view |> element("#option-#{ctx.noodle.id}-#{noodle.id}") |> render_click()
      view |> element("#option-#{egg.id}-plus") |> render_click()
      view |> element("#option-#{egg.id}-plus") |> render_click()
      assert has_element?(view, "#add-line", "เสร็จ · 70")

      view |> element("#add-line") |> render_click()

      assert_patch(view, ~p"/tables/1/menu?#{[category: ctx.bowl.category_id]}")
      assert has_element?(view, "#order-bar-total", "70")
    end

    test "สั่งชามต่อ saves the bowl and carries its choices to the next", %{conn: conn} = ctx do
      noodle = hd(ctx.noodle.options)

      {:ok, view, _html} = live(conn, ~p"/tables/1/menu/#{ctx.bowl.id}")

      view |> element("#option-#{ctx.noodle.id}-#{noodle.id}") |> render_click()
      view |> element("#add-another") |> render_click()

      assert has_element?(view, "#bowl-pill", "ชามที่ 2")
      assert has_element?(view, "#added-bowls", "เพิ่มแล้ว 1 ชาม")
      assert has_element?(view, "#option-#{ctx.noodle.id}-#{noodle.id}[aria-pressed='true']")
      assert has_element?(view, "#add-line", "เสร็จ · รวม 100")

      assert [%{id: id, quantity: 1}] =
               ctx.table |> Orders.get_open_order() |> Orders.draft_lines()

      view |> element("#added-bowl-#{id}-remove") |> render_click()
      refute has_element?(view, "#added-bowls")
    end

    test "the note and takeaway are saved on the line", %{conn: conn} = ctx do
      noodle = hd(ctx.noodle.options)

      {:ok, view, _html} = live(conn, ~p"/tables/1/menu/#{ctx.bowl.id}")

      view |> element("#option-#{ctx.noodle.id}-#{noodle.id}") |> render_click()
      view |> form("#line-form", line: %{note: "แยกน้ำ"}) |> render_change()
      ui_change(view, "#line-takeaway")
      view |> element("#add-line") |> render_click()

      assert [%{note: "แยกน้ำ", takeaway: true}] =
               ctx.table |> Orders.get_open_order() |> Orders.draft_lines()
    end

    test "editing an unsent line keeps its choices", %{conn: conn} = ctx do
      line = add_bowl(ctx)
      [_regular, special] = ctx.bowl.price_variants

      {:ok, view, _html} = live(conn, ~p"/tables/1/lines/#{line.id}/edit")

      view |> element("#size-#{special.id}") |> render_click()
      view |> element("#add-line", "บันทึกการแก้ไข · 60 บาท") |> render_click()

      assert_redirect(view, ~p"/tables/1")

      assert [%{unit_price: 60, variant_name: "พิเศษ"}] =
               ctx.table |> Orders.get_open_order() |> Orders.draft_lines()
    end

    test "saving a line that is gone meanwhile goes back to the summary", %{conn: conn} = ctx do
      line = add_bowl(ctx)
      {:ok, view, _html} = live(conn, ~p"/tables/1/lines/#{line.id}/edit")

      # removed without a broadcast, as if the save raced the other device
      SanehRoiRos.Repo.delete!(line)
      view |> element("#add-line") |> render_click()

      {path, flash} = assert_redirect(view)
      assert path == ~p"/tables/1"
      assert flash["line_gone"]
    end

    test "a line already sent cannot be edited", %{conn: conn} = ctx do
      line = add_bowl(ctx)
      Orders.send_to_kitchen(ctx.table)

      assert {:error, {:live_redirect, %{to: "/tables/1"}}} =
               live(conn, ~p"/tables/1/lines/#{line.id}/edit")
    end
  end

  describe "summary" do
    test "sends the unsent lines and returns to the table plan", %{conn: conn} = ctx do
      add_bowl(ctx)

      {:ok, view, _html} = live(conn, ~p"/tables/1")
      assert has_element?(view, "#send-to-kitchen", "ส่งเข้าครัว · รอบ 1")

      view |> element("#send-to-kitchen") |> render_click()

      {path, flash} = assert_redirect(view)
      assert %{rounds: [round]} = Orders.get_open_order(ctx.table)
      assert path == ~p"/"
      assert flash["sent"] == "1:#{round.queue_no}:#{round.id}"
    end

    test "shows sent rounds apart from what is added afterwards", %{conn: conn} = ctx do
      add_bowl(ctx)
      {:ok, round} = Orders.send_to_kitchen(ctx.table)
      line = add_bowl(ctx)

      {:ok, view, _html} = live(conn, ~p"/tables/1")

      assert has_element?(view, "#rounds-#{round.id}", "##{round.queue_no}")
      assert has_element?(view, "#send-to-kitchen", "ส่งเข้าครัว · รอบ 2")
      assert has_element?(view, "#summary-footer", "รอบ 1: 50 + รอบ 2: 50")
      assert has_element?(view, "#drafts-#{line.id}")
      assert has_element?(view, "#summary-footer [data-role='total']", "100")
    end

    test "lowering the quantity to 0 removes the line", %{conn: conn} = ctx do
      line = add_bowl(ctx)

      {:ok, view, _html} = live(conn, ~p"/tables/1")

      view |> element("#drafts-#{line.id}-qty-minus") |> render_click()

      refute has_element?(view, "#drafts-#{line.id}")
      refute has_element?(view, "#send-to-kitchen")
      assert has_element?(view, "#order-empty")
    end

    test "takeaway can be switched per line", %{conn: conn} = ctx do
      line = add_bowl(ctx)

      {:ok, view, _html} = live(conn, ~p"/tables/1")

      view |> element("#drafts-#{line.id}-takeaway") |> render_click()

      assert has_element?(view, "#drafts-#{line.id}-takeaway[aria-pressed='true']")
    end
  end
end
