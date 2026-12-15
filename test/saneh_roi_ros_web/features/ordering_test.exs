defmodule SanehRoiRosWeb.Features.OrderingTest do
  @moduledoc """
  รับออเดอร์ in a real browser (phone viewport): table plan → menu → options
  sheet → summary → kitchen, over two rounds.
  """
  # Not async: every test shares the shop's queue counter for the day.
  use SanehRoiRosWeb.FeatureCase, async: false

  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Orders

  setup do
    categories = Menu.list_categories()
    by_name = Map.new(categories, &{&1.name, &1})
    tab = fn name -> "#order-tabs-#{Enum.find_index(categories, &(&1.name == name))}" end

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
        category_id: by_name["ก๋วยเตี๋ยว"].id,
        name: "น้ำใส",
        option_group_ids: [noodle.id, egg.id]
      )

    tea =
      item_fixture(
        category_id: by_name["เครื่องดื่ม"].id,
        name: "ชาไทย",
        drink_group: "น้ำชง",
        price_variants: %{
          "0" => %{"name" => "ขวด", "price" => "20"},
          "1" => %{"name" => "แก้ว", "price" => "25"}
        }
      )

    meatballs =
      item_fixture(
        category_id: by_name["เพิ่มเติม"].id,
        name: "ลูกชิ้นลวก",
        price_variants: %{
          "0" => %{"name" => "30", "price" => "30"},
          "1" => %{"name" => "40", "price" => "40"}
        }
      )

    %{
      tab: tab,
      bowl: bowl,
      noodle: noodle,
      egg: egg,
      tea: tea,
      meatballs: meatballs,
      table: Orders.get_table_by_number!(1)
    }
  end

  defp phone_session(session), do: set_viewport(session, phone())

  defp drafts(table), do: table |> Orders.get_open_order() |> Orders.draft_lines()

  defp line_for(table, item) do
    eventually(fn -> Enum.find(drafts(table), &(&1.menu_item_id == item.id)) end)
  end

  feature "a table orders, edits a line, sends round 1, then orders more in round 2",
          %{session: session} = ctx do
    %{bowl: bowl, noodle: noodle, egg: egg, tea: tea, table: table} = ctx
    [regular, special] = bowl.price_variants
    [small | _] = noodle.options
    [egg_option] = egg.options
    [_bottle, glass] = tea.price_variants

    # --- table plan: table 1 is free and opens the menu
    session = session |> phone_session() |> visit_live("/", "order-tables")
    assert_has(session, css("#tables-1[href='/tables/1/menu']:not([data-busy])"))

    click_centered(session, "#tables-1")
    await_live(session, "order-menu")
    assert_has(session, css("#order-bar", count: 0))

    # --- noodles tab → the bowl's options sheet
    click_centered(session, ctx.tab.("ก๋วยเตี๋ยว"))
    click_centered(session, "#entries-#{bowl.id}")
    assert_has(session, css("#order-item"))

    # the required noodle choice blocks adding
    assert_has(session, css("#add-line[disabled]"))

    click_centered(session, "#size-#{special.id}")
    assert_has(session, css("#size-#{special.id}[aria-pressed='true']"))
    assert_has(session, css("#add-line[disabled]"))

    click_centered(session, "#option-#{noodle.id}-#{small.id}")
    assert_has(session, css("#option-#{noodle.id}-#{small.id}[aria-pressed='true']"))
    assert_has(session, css("#add-line:not([disabled])"))

    # counted option: two eggs
    click_centered(session, "#option-#{egg_option.id}-plus")
    assert_has(session, css("#option-#{egg_option.id}-value", text: "1"))
    click_centered(session, "#option-#{egg_option.id}-plus")
    assert_has(session, css("#option-#{egg_option.id}-value", text: "2"))

    fill_in(session, css("#line_note"), with: "แยกน้ำ")
    click_centered(session, "#add-line")

    # back on the menu with the bowl counted in the order bar
    assert_has(session, css("#order-menu"))
    assert_has(session, css("#entries-#{bowl.id}-count", text: "1"))
    assert_has(session, css("#order-bar-total", text: "80"))

    bowl_line = line_for(table, bowl)
    assert %{variant_name: "พิเศษ", unit_price: 80, note: "แยกน้ำ", quantity: 1} = bowl_line

    # --- drinks tab: two glasses with the stepper
    click_centered(session, ctx.tab.("เครื่องดื่ม"))
    stepper = "#entries-#{tea.id}-#{glass.id}"
    click_centered(session, "#{stepper}-plus")
    assert_has(session, css("#{stepper}-value", text: "1"))
    click_centered(session, "#{stepper}-plus")
    assert_has(session, css("#{stepper}-value", text: "2"))
    assert_has(session, css("#order-bar-total", text: "130"))

    # --- summary
    click_centered(session, "#order-bar-cta")
    await_live(session, "order-summary")
    tea_line = line_for(table, tea)
    assert_has(session, css("#drafts-#{bowl_line.id}"))
    assert_has(session, css("#drafts-#{tea_line.id}"))
    assert_has(session, css("#send-to-kitchen"))
    assert_has(session, css("#pay-start", count: 0))

    # a second identical bowl from the line's stepper
    click_centered(session, "#drafts-#{bowl_line.id}-qty-plus")
    assert_has(session, css("#drafts-#{bowl_line.id}-qty-value", text: "2"))
    assert_has(session, css("#summary-footer [data-role='total']", text: "210"))

    # --- edit the unsent bowl: back to the regular size
    click_centered(session, "#drafts-#{bowl_line.id}-edit")
    await_live(session, "order-item")
    assert_has(session, css("#size-#{special.id}[aria-pressed='true']"))
    assert_has(session, css("#option-#{noodle.id}-#{small.id}[aria-pressed='true']"))
    assert_has(session, css("#line_note", text: "แยกน้ำ"))

    click_centered(session, "#size-#{regular.id}")
    assert_has(session, css("#size-#{regular.id}[aria-pressed='true']"))
    click_centered(session, "#add-line")

    await_live(session, "order-summary")
    assert_has(session, css("#summary-footer [data-role='total']", text: "190"))

    assert %{variant_name: "ธรรมดา", unit_price: 70, note: "แยกน้ำ", quantity: 2} =
             line_for(table, bowl)

    # --- send round 1
    click_centered(session, "#send-to-kitchen")
    await_live(session, "order-tables")

    %{rounds: [round1]} = Orders.get_open_order(table)

    # the confirmation banner and the highlighted tile show the queue number…
    assert_has(session, css("#sent-banner", text: "##{round1.queue_no}"))
    assert_has(session, css("#tables-1[data-fresh]"))
    assert_has(session, css("#tables-1 [data-role='queues']", text: "##{round1.queue_no}"))

    # …then the banner goes, and the table stays busy, opening its summary
    # (the banner lives 3s — as long as Wallaby's default wait — so allow more)
    eventually(
      fn -> eval_js(session, ~s|return !document.getElementById("sent-banner")|) end,
      6_000
    )

    assert_has(session, css("#tables-1[data-busy][href='/tables/1']:not([data-fresh])"))
    assert drafts(table) == []

    # --- round 2
    click_centered(session, "#tables-1")
    await_live(session, "order-summary")
    assert_has(session, css("#rounds-#{round1.id}"))
    assert_has(session, css("#send-to-kitchen", count: 0))
    assert_has(session, css("#pay-start"))

    click_centered(session, "#order-more")
    await_live(session, "order-menu")

    # a price button adds with one tap and says so in a toast
    click_centered(session, ctx.tab.("เพิ่มเติม"))
    [thirty, _forty] = ctx.meatballs.price_variants
    click_centered(session, "#entries-#{ctx.meatballs.id}-#{thirty.id}")
    assert_has(session, css("[data-toast-id='toast']"))
    assert_has(session, css("#toast-shown-action"))
    assert_has(session, css("#order-bar-total", text: "30"))

    click_centered(session, "#order-bar-cta")
    await_live(session, "order-summary")
    meatball_line = line_for(table, ctx.meatballs)
    assert_has(session, css("#drafts-#{meatball_line.id}"))
    assert_has(session, css("#rounds-#{round1.id}"))
    assert_has(session, css("#summary-footer [data-role='total']", text: "220"))

    click_centered(session, "#send-to-kitchen")
    await_live(session, "order-tables")

    %{rounds: [^round1, round2]} = Orders.get_open_order(table)
    assert round2.queue_no != round1.queue_no
    assert_has(session, css("#sent-banner", text: "##{round2.queue_no}"))

    assert_has(
      session,
      css("#tables-1 [data-role='queues']", text: "##{round1.queue_no} ##{round2.queue_no}")
    )

    # the summary lists both rounds, nothing left to send
    click_centered(session, "#tables-1")
    await_live(session, "order-summary")
    assert_has(session, css("#sent-rounds > article", count: 2))
    assert_has(session, css("#draft-section", count: 0))
  end

  feature "สั่งชามต่อ keeps the choices for the next bowl, and a bowl can be removed",
          %{session: session} = ctx do
    %{bowl: bowl, noodle: noodle, table: table} = ctx
    [small | _] = noodle.options

    session = session |> phone_session() |> visit_live("/tables/1/menu/#{bowl.id}", "order-item")
    assert_has(session, css("#add-another[disabled]"))

    click_centered(session, "#option-#{noodle.id}-#{small.id}")
    click_centered(session, "#add-another")

    assert_has(session, css("#added-bowls"))
    assert_has(session, css("#bowl-pill", text: "2"))
    assert_has(session, css("#option-#{noodle.id}-#{small.id}[aria-pressed='true']"))

    # ใส่ถุงกลับบ้าน for the second bowl
    click_centered(session, "#line-takeaway")
    assert_has(session, css("#line-takeaway[aria-checked='true']"))
    click_centered(session, "#add-line")
    assert_has(session, css("#order-menu"))

    assert [%{takeaway: false} = first, %{takeaway: true} = second] =
             Enum.sort_by(drafts(table), & &1.id)

    # reopen the bowl, add one with the other noodle, then remove it from the sheet
    [_small, big] = noodle.options
    click_centered(session, "#entries-#{bowl.id}")
    assert_has(session, css("#order-item"))
    click_centered(session, "#option-#{noodle.id}-#{big.id}")
    click_centered(session, "#add-another")
    assert_has(session, css("#added-bowls"))
    third = eventually(fn -> Enum.find(drafts(table), &(&1.id not in [first.id, second.id])) end)

    click_centered(session, "#added-bowl-#{third.id}-remove")
    assert_has(session, css("#added-bowls", count: 0))
    assert [first.id, second.id] == drafts(table) |> Enum.map(& &1.id) |> Enum.sort()
  end

  feature "the table plan updates when another device sends an order",
          %{session: session} = ctx do
    session = session |> phone_session() |> visit_live("/", "order-tables")
    assert_has(session, css("#tables-1:not([data-busy])"))

    [regular | _] = ctx.bowl.price_variants
    small = hd(ctx.noodle.options)

    {:ok, _line} =
      Orders.add_line(ctx.table, ctx.bowl, regular.id, %{ctx.noodle.id => %{small.id => 1}})

    {:ok, round} = Orders.send_to_kitchen(ctx.table)

    assert_has(session, css("#tables-1[data-busy]"))
    assert_has(session, css("#tables-1 [data-role='queues']", text: "##{round.queue_no}"))
    assert_has(session, css("#table-status", text: "มีลูกค้า 1 โต๊ะ"))
  end
end
