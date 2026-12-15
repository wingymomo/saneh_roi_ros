defmodule SanehRoiRosWeb.Features.MenuManagementTest do
  @moduledoc """
  จัดการเมนู in a real browser: creating and editing items (sizes, option
  groups), the sold-out switch, validation, and that every change reaches
  the ordering screen.
  """
  use SanehRoiRosWeb.FeatureCase, async: false

  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu

  setup do
    categories = Map.new(Menu.list_categories(), &{&1.name, &1})
    %{noodles: categories["ก๋วยเตี๋ยว"]}
  end

  defp open_menu_form(session, path) do
    session
    |> resize_window(1280, 900)
    |> visit_live(path, "menu-form")
  end

  defp ordering_menu(session, category) do
    visit_live(session, "/tables/1/menu?category=#{category.id}", "order-menu")
  end

  feature "creates an item with sizes and a new option group, and it can be ordered",
          %{session: session, noodles: noodles} do
    session = open_menu_form(session, "/menu/new?category=#{noodles.id}")

    session
    |> fill_in(css("#item_name"), with: "เย็นตาโฟ")
    |> fill_in(css("#item_price_variants_0_price"), with: "50")

    # "+ เพิ่มขนาด" adds a row through the form's change event
    click_centered(session, "#add-variant")
    assert_has(session, css("#variant-row-1"))

    session
    |> fill_in(css("#item_price_variants_1_name"), with: "พิเศษ")
    |> fill_in(css("#item_price_variants_1_price"), with: "60")

    # the preview follows the typed sizes
    assert_has(session, css("#item-preview-variant-1"))

    # option group: pick screen → new group
    click_centered(session, "#add-group")
    assert_has(session, css("#group-picker"))
    click_centered(session, "#new-group")
    assert_has(session, css("#group-editor"))

    session
    |> fill_in(css("#group_name"), with: "เส้น")
    |> fill_in(css("#group_options_0_name"), with: "เส้นเล็ก")

    click_centered(session, "label[for='group-required']")

    eventually(fn ->
      eval_js(session, ~s|return document.getElementById("group-required").checked|)
    end)

    click_centered(session, "#add-option")
    assert_has(session, css("#option-row-1"))
    fill_in(session, css("#group_options_1_name"), with: "เส้นใหญ่")

    click_centered(session, "#add-option")
    assert_has(session, css("#option-row-2"))

    session
    |> fill_in(css("#group_options_2_name"), with: "บะหมี่หยก")
    |> fill_in(css("#group_options_2_price_text"), with: "5")

    click_centered(session, "#save-group")

    # back on the item form, with the unsaved input kept and the group attached
    assert_has(session, css("#item-form"))
    assert_has(session, css("#item_name[value='เย็นตาโฟ']"))
    [group] = Menu.list_option_groups()
    assert group.required
    assert Enum.map(group.options, & &1.name) == ["เส้นเล็ก", "เส้นใหญ่", "บะหมี่หยก"]
    assert_has(session, css("#item-group-#{group.id}"))

    click_centered(session, "#save-item")

    # saved: back on the list of its category, with a toast
    assert_has(session, css(".phx-connected #menu-manage"))
    assert_has(session, css("[data-toast-id='toast']"))
    [item] = Menu.list_items(noodles.id)
    assert item.name == "เย็นตาโฟ"
    assert Enum.map(item.price_variants, &{&1.name, &1.price}) == [{"ธรรมดา", 50}, {"พิเศษ", 60}]
    assert_has(session, css("#items-#{item.id}"))

    # the ordering screen offers it, with its sizes and the required group
    session = ordering_menu(session, noodles)
    click_centered(session, "#entries-#{item.id}")
    assert_has(session, css(".phx-connected #order-item"))

    [regular, special] = item.price_variants
    assert_has(session, css("#size-#{regular.id}[aria-pressed='true']"))
    assert_has(session, css("#size-#{special.id}"))
    assert_has(session, css("#section-group-#{group.id}"))
    assert_has(session, css("#add-line[disabled]"))
  end

  feature "edits an item and the ordering screen shows the change",
          %{session: session, noodles: noodles} do
    group = option_group_fixture(%{"name" => "เส้น"})
    item = item_fixture(category_id: noodles.id, name: "น้ำตก")
    [regular, _special] = item.price_variants

    session = open_menu_form(session, "/menu/#{item.id}/edit")

    session
    |> fill_in(css("#item_name"), with: "น้ำตกหมู")
    |> fill_in(css("#item_price_variants_0_price"), with: "55")

    # attach an existing group from the picker
    click_centered(session, "#add-group")
    click_centered(session, "#pick-group-#{group.id}")
    assert_has(session, css("#item-group-#{group.id}"))
    # the picker kept the edited name
    assert_has(session, css("#item_name[value='น้ำตกหมู']"))

    click_centered(session, "#save-item")
    assert_has(session, css(".phx-connected #menu-manage"))
    assert_has(session, css("#items-#{item.id}-edit", text: "น้ำตกหมู"))

    item = Menu.get_item!(item.id)
    assert item.name == "น้ำตกหมู"
    assert hd(item.price_variants).price == 55
    assert [%{option_group_id: group_id}] = item.item_option_groups
    assert group_id == group.id

    session = ordering_menu(session, noodles)
    assert_has(session, css("#entries-#{item.id}", text: "น้ำตกหมู"))

    click_centered(session, "#entries-#{item.id}")
    assert_has(session, css(".phx-connected #order-item"))
    assert_has(session, css("#size-#{regular.id}", text: "55"))
    assert_has(session, css("#section-group-#{group.id}"))
  end

  feature "sold out today greys the item on the ordering screen until re-opened",
          %{session: session, noodles: noodles} do
    item = item_fixture(category_id: noodles.id, name: "เย็นตาโฟ")
    switch = "#items-#{item.id}-switch"

    session = visit_live(session, "/menu?category=#{noodles.id}", "menu-manage")
    assert_has(session, css("#{switch}[aria-checked='true']"))

    click_centered(session, switch)
    assert_has(session, css("#items-#{item.id}[data-sold-out]"))
    assert_has(session, css("#{switch}[aria-checked='false']"))
    assert_has(session, css("#toast-shown-action"))
    assert Menu.sold_out?(Menu.get_item!(item.id), Menu.today())

    [regular, _special] = item.price_variants

    # ordering: grey, without its price buttons, and opening it directly bounces back
    session = ordering_menu(session, noodles)
    assert_has(session, css("#entries-#{item.id}[data-sold-out]"))
    refute_has(session, css("#entries-#{item.id}-#{regular.id}"))

    session
    |> visit("/tables/1/menu/#{item.id}")
    |> assert_has(css(".phx-connected #order-menu"))

    refute_has(session, css("#order-item"))

    # re-open with the switch
    session = visit_live(session, "/menu?category=#{noodles.id}", "menu-manage")
    click_centered(session, switch)
    assert_has(session, css("#{switch}[aria-checked='true']"))
    assert_has(session, css("#items-#{item.id}[data-sold-out]", count: 0))

    # back on sale: its price button adds it again
    session = ordering_menu(session, noodles)
    refute_has(session, css("#entries-#{item.id}[data-sold-out]"))
    click_centered(session, "#entries-#{item.id}-#{regular.id}")
    assert_has(session, css("#order-bar"))
  end

  feature "the toast's undo reverts the sold-out switch", %{session: session, noodles: noodles} do
    item = item_fixture(category_id: noodles.id)

    session = visit_live(session, "/menu?category=#{noodles.id}", "menu-manage")
    click_centered(session, "#items-#{item.id}-switch")
    assert_has(session, css("#items-#{item.id}[data-sold-out]"))

    click_centered(session, "#toast-shown-action")
    assert_has(session, css("#items-#{item.id}[data-sold-out]", count: 0))
    assert_has(session, css("#items-#{item.id}-switch[aria-checked='true']"))
    refute Menu.sold_out?(Menu.get_item!(item.id), Menu.today())
  end

  feature "bad input shows errors and saves nothing until fixed",
          %{session: session, noodles: noodles} do
    session = open_menu_form(session, "/menu/new?category=#{noodles.id}")

    # clearing the default size name shows its error while typing (and does
    # not crash the page)
    fill_in(session, css("#item_price_variants_0_name"), with: "")
    assert_has(session, css("#item_price_variants_0_name[aria-invalid='true']"))

    # a negative price is stopped by the browser (min="0") before it is sent
    fill_in(session, css("#item_price_variants_0_price"), with: "-5")
    click_centered(session, "#save-item")
    assert_has(session, css("#item_price_variants_0_price:invalid"))
    assert current_path(session) == "/menu/new"

    # an empty price reaches the server, which rejects the whole item
    fill_in(session, css("#item_price_variants_0_price"), with: "")
    click_centered(session, "#save-item")

    assert_has(session, css("#item_name[aria-invalid='true']"))
    assert_has(session, css("#item_price_variants_0_name[aria-invalid='true']"))
    assert_has(session, css("#item_price_variants_0_price[aria-invalid='true']"))
    assert current_path(session) == "/menu/new"
    assert Menu.list_items(noodles.id) == []

    # an option group without a name is not saved either
    click_centered(session, "#add-group")
    click_centered(session, "#new-group")
    assert_has(session, css("#group-editor"))
    fill_in(session, css("#group_options_0_name"), with: "เส้นเล็ก")
    click_centered(session, "#save-group")
    assert_has(session, css("#group_name[aria-invalid='true']"))
    assert_has(session, css("#group-editor"))
    assert Menu.list_option_groups() == []

    # back to the item form (the top bar's back patches, keeping the input) and fix it
    click_centered(session, "#group-editor header a")
    assert_has(session, css("#item-form"))

    session
    |> fill_in(css("#item_name"), with: "เกาเหลา")
    |> fill_in(css("#item_price_variants_0_name"), with: "ธรรมดา")
    |> fill_in(css("#item_price_variants_0_price"), with: "45")

    assert_has(session, css("#item_name[aria-invalid='true']", count: 0))
    click_centered(session, "#save-item")

    assert_has(session, css(".phx-connected #menu-manage"))
    assert [%{name: "เกาเหลา", price_variants: [%{price: 45}]}] = Menu.list_items(noodles.id)
  end
end
