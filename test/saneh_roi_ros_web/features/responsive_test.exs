defmodule SanehRoiRosWeb.Features.ResponsiveTest do
  @moduledoc """
  Key screens at a phone (390×844) and a desktop (1440×900) viewport.

  Phone is the base layout. On desktop the screens must use the width (more
  grid columns, a side rail instead of the bottom bar, two-column forms) —
  never a phone-width column. Focused screens (summary, options sheet, option
  group editor) are deliberately capped, so they are checked for a readable
  centred column instead. Nothing may scroll sideways at either size.

  These assert layout geometry, not pixels.
  """
  use SanehRoiRosWeb.FeatureCase, async: false

  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Orders

  # The side rail is 224px wide from `lg:` (`lg:w-56`).
  @rail 224

  setup do
    categories = Map.new(Menu.list_categories(), &{&1.name, &1})
    noodles = categories["ก๋วยเตี๋ยว"]
    group = option_group_fixture(%{"name" => "เส้น"})

    items =
      for name <- ~w(น้ำใส น้ำตก ต้มยำ เย็นตาโฟ เกาเหลา แห้ง) do
        item_fixture(category_id: noodles.id, name: name, option_group_ids: [group.id])
      end

    bowl = hd(items)
    table = Orders.get_table_by_number!(1)

    {:ok, _line} =
      Orders.add_line(table, bowl, hd(bowl.price_variants).id, %{
        group.id => %{hd(group.options).id => 1}
      })

    # table 4 has a sent order, so it can be paid
    pay_table = Orders.get_table_by_number!(4)

    {:ok, _line} =
      Orders.add_line(pay_table, bowl, hd(bowl.price_variants).id, %{
        group.id => %{hd(group.options).id => 1}
      })

    {:ok, _round} = Orders.send_to_kitchen(pay_table)

    %{bowl: bowl, noodles: noodles}
  end

  defp open(session, viewport, path, root) do
    session
    |> set_viewport(viewport)
    |> visit_live(path, root)
  end

  # Returns the layout facts after checking the viewport and sideways scroll.
  defp checked_layout(session, {width, _height}, selectors) do
    facts = layout(session, selectors)
    assert facts["viewport"] == width, "viewport is #{facts["viewport"]}px, expected #{width}px"

    assert facts["scroll_width"] <= facts["viewport"],
           "page scrolls sideways: #{facts["scroll_width"]}px wide in a #{width}px viewport"

    for selector <- selectors do
      assert facts["rects"][selector], "#{selector} is not on the page"
    end

    facts["rects"]
  end

  defp assert_bottom_bar(rects, {width, height}) do
    nav = rects["#bottom-nav"]
    assert_in_delta nav["width"], width, 1
    assert_in_delta nav["bottom"], height, 1
    assert nav["height"] < 100
  end

  defp assert_side_rail(rects, {_width, height}) do
    nav = rects["#bottom-nav"]
    assert_in_delta nav["left"], 0, 1
    assert_in_delta nav["width"], @rail, 1
    assert_in_delta nav["height"], height, 1
  end

  # A content block clearly wider than a phone, right of the rail.
  defp assert_wide(rect, {width, _height}, min_width) do
    assert rect["width"] >= min_width,
           "only #{rect["width"]}px wide on a #{width}px screen (min #{min_width}px)"

    assert rect["left"] >= @rail - 1, "content is under the side rail"
  end

  # A capped column: readable width, centred in the space right of the rail.
  defp assert_centred_column(rect, {width, _height}, min_width) do
    assert rect["width"] >= min_width, "column is only #{rect["width"]}px wide"
    left_gap = rect["left"] - @rail
    right_gap = width - rect["right"]
    assert_in_delta left_gap, right_gap, 40
  end

  feature "table plan", %{session: session} do
    session = open(session, phone(), "/", "order-tables")
    rects = checked_layout(session, phone(), ["#tables", "#bottom-nav"])
    assert grid_columns(session, "#tables") == 3
    assert_bottom_bar(rects, phone())

    session = open(session, desktop(), "/", "order-tables")
    rects = checked_layout(session, desktop(), ["#tables", "#bottom-nav"])
    assert grid_columns(session, "#tables") == 6
    assert_wide(rects["#tables"], desktop(), 1100)
    assert_side_rail(rects, desktop())
  end

  feature "ordering menu", %{session: session, noodles: noodles} do
    path = "/tables/1/menu?category=#{noodles.id}"

    session = open(session, phone(), path, "order-menu")
    rects = checked_layout(session, phone(), ["#order-entries", "#order-tabs", "#order-bar"])
    assert grid_columns(session, "#order-entries") == 3
    # the order bar sits inside the phone width
    assert rects["#order-bar"]["right"] <= 390

    session = open(session, desktop(), path, "order-menu")

    rects =
      checked_layout(session, desktop(), ["#order-entries", "#order-tabs", "#bottom-nav"])

    assert grid_columns(session, "#order-entries") == 6
    assert_wide(rects["#order-entries"], desktop(), 1100)
    assert_side_rail(rects, desktop())
  end

  feature "options sheet", %{session: session, bowl: bowl} do
    path = "/tables/1/menu/#{bowl.id}"

    session = open(session, phone(), path, "order-item")
    rects = checked_layout(session, phone(), ["#line-form", "#line-footer"])
    assert rects["#line-form"]["width"] >= 300

    session = open(session, desktop(), path, "order-item")
    rects = checked_layout(session, desktop(), ["#line-form", "#bottom-nav"])
    assert_centred_column(rects["#line-form"], desktop(), 600)
    assert_side_rail(rects, desktop())
  end

  feature "order summary", %{session: session} do
    session = open(session, phone(), "/tables/1", "order-summary")
    rects = checked_layout(session, phone(), ["#draft-lines", "#summary-footer"])
    assert rects["#draft-lines"]["width"] >= 340
    # phones give the summary the whole screen (no bottom bar)
    assert_has(session, css("#bottom-nav", visible: false))

    session = open(session, desktop(), "/tables/1", "order-summary")
    rects = checked_layout(session, desktop(), ["#draft-lines", "#bottom-nav"])
    assert_centred_column(rects["#draft-lines"], desktop(), 700)
    assert_side_rail(rects, desktop())
  end

  feature "menu management list", %{session: session, noodles: noodles} do
    path = "/menu?category=#{noodles.id}"

    session = open(session, phone(), path, "menu-manage")
    rects = checked_layout(session, phone(), ["#menu-items", "#menu-search", "#bottom-nav"])
    assert grid_columns(session, "#menu-items") == 1
    assert_bottom_bar(rects, phone())

    session = open(session, desktop(), path, "menu-manage")
    rects = checked_layout(session, desktop(), ["#menu-items", "#menu-search", "#bottom-nav"])
    assert grid_columns(session, "#menu-items") == 3
    assert_wide(rects["#menu-items"], desktop(), 1100)
    assert_side_rail(rects, desktop())
  end

  feature "menu item form", %{session: session, bowl: bowl} do
    path = "/menu/#{bowl.id}/edit"
    selectors = ["#item-form", "#item_name", "#item-preview"]

    session = open(session, phone(), path, "menu-form")
    rects = checked_layout(session, phone(), selectors)
    # one column: the preview comes below the fields
    assert rects["#item-preview"]["top"] > rects["#item_name"]["bottom"]

    session = open(session, desktop(), path, "menu-form")
    rects = checked_layout(session, desktop(), selectors ++ ["#bottom-nav"])
    assert_wide(rects["#item-form"], desktop(), 1000)
    # two columns: the preview sits beside the fields
    assert rects["#item-preview"]["left"] > rects["#item_name"]["right"]
    assert_side_rail(rects, desktop())
  end

  feature "option group editor", %{session: session} do
    path = "/menu/new?group=new"

    session = open(session, phone(), path, "group-editor")
    rects = checked_layout(session, phone(), ["#group-form"])
    assert rects["#group-form"]["width"] >= 340

    session = open(session, desktop(), path, "group-editor")
    rects = checked_layout(session, desktop(), ["#group-form", "#bottom-nav"])
    assert_centred_column(rects["#group-form"], desktop(), 600)
    assert_side_rail(rects, desktop())
  end

  feature "payment", %{session: session} do
    selectors = ["#bill", "#pay-method", "#pay-footer"]

    session = open(session, phone(), "/tables/4/pay", "pay")
    rects = checked_layout(session, phone(), selectors)
    assert rects["#bill"]["width"] >= 340
    # one column: the payment method comes below the bill
    assert rects["#pay-method"]["top"] > rects["#bill"]["bottom"]

    session = open(session, desktop(), "/tables/4/pay", "pay")
    rects = checked_layout(session, desktop(), selectors ++ ["#bottom-nav"])
    # two columns: bill and payment side by side, in a wide centred column
    assert rects["#pay-method"]["left"] > rects["#bill"]["right"]
    assert rects["#bill"]["width"] >= 400

    both = %{
      "left" => rects["#bill"]["left"],
      "right" => rects["#pay-method"]["right"],
      "width" => rects["#pay-method"]["right"] - rects["#bill"]["left"]
    }

    assert_centred_column(both, desktop(), 900)
    assert_side_rail(rects, desktop())
  end
end
