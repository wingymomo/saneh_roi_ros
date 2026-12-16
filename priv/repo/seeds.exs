# Dev seed data: the menu from the design handoff (docs/design-handoff/HANDOFF.md §5),
# checked against the ordering screens on the design canvas (OrderMenu,
# OrderOptions, OrderRice*, OrderSides*, OrderExtras, DrinksInline,
# OrderIceCream, OrderSnacks) and the kitchen tickets.
#
# NOTE: this comes from the mockups and still has to be confirmed with the
# shop before it is used for real. Items marked GUESS are not settled by the
# mockups.
#
# What the menu model cannot say yet: ทะเล costs 90 / 130 (a surcharge that
# depends on the size, here 40 / 70), and ice cream counts scoops per flavour
# (here a flavour is picked or not).
#
# The categories themselves are created by a migration.
#
#     mix run priv/repo/seeds.exs
#
# Running it again does nothing once any menu item exists.

alias SanehRoiRos.Menu
alias SanehRoiRos.Repo

if Repo.aggregate(Menu.Item, :count) > 0 do
  IO.puts("Menu already seeded — skipping.")
else
  categories = Map.new(Menu.list_categories(), &{&1.name, &1.id})

  indexed = fn list -> list |> Enum.with_index() |> Map.new(fn {v, i} -> {"#{i}", v} end) end

  group = fn name, opts, options ->
    {:ok, group} =
      Menu.save_option_group(Menu.new_option_group(), %{
        "name" => name,
        "multi" => to_string(Keyword.get(opts, :multi, false)),
        "required" => to_string(Keyword.get(opts, :required, false)),
        "max_select" => Keyword.get(opts, :max_select),
        "options" =>
          indexed.(
            Enum.map(options, fn
              {name, price} -> %{"name" => name, "price_text" => price}
              name -> %{"name" => name}
            end)
          )
      })

    group.id
  end

  item = fn category, name, variants, opts ->
    {:ok, _} =
      Menu.create_item(%{
        "category_id" => categories[category],
        "name" => name,
        "short_names" => opts[:short_names],
        "drink_group" => opts[:drink_group],
        "print_to_kitchen" => Keyword.get(opts, :print, true),
        "price_variants" =>
          indexed.(Enum.map(variants, fn {n, p} -> %{"name" => n, "price" => p} end)),
        "option_group_ids" => Keyword.get(opts, :groups, [])
      })
  end

  # ก๋วยเตี๋ยว
  noodle = group.("เส้น", [required: true], ~w(เส้นเล็ก เส้นใหญ่ เส้นหมี่ขาว บะหมี่ วุ้นเส้น มาม่า))

  meat =
    group.("เนื้อสัตว์", [], [
      "หมูหมัก",
      "หมูตุ๋น",
      "หมูสับ",
      "หมูแดง",
      "หมูรวม",
      "ไก่ฉีก",
      {"ทะเล", "40 / 70"}
    ])

  # GUESS: shown once ทะเล is picked; the mockup does not say single or multi.
  seafood = group.("ทะเลใส่อะไร", [], ~w(ใส่ทุกอย่าง กุ้งล้วน หมึกล้วน หมึก+ลูกชิ้นปลา))

  # "เลือกแทนเนื้อสัตว์"; GUESS: multi.
  noodle_extra =
    group.("ตัวเลือกอื่นๆ", [multi: true], ["ผักล้วน", "ลูกชิ้นล้วน", {"เพิ่มเส้น+น้ำ", "20"}])

  # One option in a multi group is a −/+ stepper: ฟองละ +10.
  egg = group.("ไข่", [multi: true], [{"ไข่", "10"}])

  no_add =
    group.(
      "ไม่ใส่",
      [multi: true],
      ~w(ไม่ใส่ผัก ไม่ใส่ผักโรย ไม่ใส่ถั่ว ไม่ใส่กระเทียมเจียว ไม่ใส่ลูกชิ้น)
    )

  noodle_groups = [noodle, meat, seafood, noodle_extra, egg, no_add]

  # From the tile label (เรือ) and the search hint ("ตก, ตย, ขาหมู").
  short = %{"น้ำตก" => "ตก, เรือ", "ต้มยำ" => "ตย"}

  for name <-
        ~w(น้ำใส น้ำตก น้ำตกต้มยำ ต้มยำ แห้ง แห้งต้มยำ แห้งคลุก เย็นตาโฟ เย็นตาโฟต้มยำ เกาเหลา) do
    item.("ก๋วยเตี๋ยว", name, [{"ธรรมดา", 50}, {"พิเศษ", 60}],
      groups: noodle_groups,
      short_names: short[name]
    )
  end

  # ข้าว
  chicken = group.("ไก่", [required: true], ~w(ไก่ต้ม ไก่ทอด ไก่ผสม))
  skin = group.("หนัง", [], ~w(ไม่หนัง หนังน้อย เน้นหนัง))
  # "ตั้งต้นตามไก่ที่เลือก"
  dip = group.("น้ำจิ้ม", [], ~w(น้ำจิ้มไก่ต้ม น้ำจิ้มไก่ทอด))
  gravy = group.("น้ำราด", [], ~w(ไม่ราดน้ำ ราดน้อย แยกน้ำราด))
  less_rice = group.("อื่นๆ", [multi: true], ~w(ข้าวน้อย))
  no_veg = group.("ไม่ใส่", [multi: true], ~w(ไม่ใส่ผัก))
  no_veg_sausage = group.("ไม่ใส่", [multi: true], ~w(ไม่ใส่ผัก ไม่ใส่กุนเชียง))
  no_yum = group.("ไม่ใส่", [multi: true], ~w(ไม่ใส่ผัก ไม่ใส่ผักโรย ไม่ใส่หอม))
  # GUESS: required — the mockup says "เลือก 1" without a default.
  spicy = group.("ความเผ็ด", [required: true], ~w(ไม่เผ็ดเลย เผ็ดน้อย เผ็ดปกติ))
  kapi = group.("กะปิ", [], ~w(กะปินิดเดียว ไม่ใส่กะปิ))

  no_kapi =
    group.(
      "ไม่ใส่",
      [multi: true],
      ~w(ไม่ใส่หอม ไม่ใส่กุนเชียง ไม่ใส่แตงกวา ไม่ใส่ไข่ ไม่ใส่ถั่วฝักยาว ไม่ใส่มะม่วง ไม่ใส่พริก ไม่ใส่หมูหวาน)
    )

  kapi_extra = group.("อื่นๆ", [multi: true], ~w(แยกน้ำราด))

  rice = [{"ธรรมดา", 50}, {"พิเศษ", 60}]
  chicken_rice = [chicken, skin, no_veg, dip, less_rice]

  item.("ข้าว", "ข้าวมันไก่", rice, groups: chicken_rice)
  item.("ข้าว", "ข้าวหน้าไก่", rice, groups: chicken_rice)
  item.("ข้าว", "ข้าวหมูแดง", rice, groups: [no_veg_sausage, gravy, less_rice])
  item.("ข้าว", "ข้าวขาหมู", rice, groups: [skin, no_veg, gravy, less_rice])
  item.("ข้าว", "ข้าวหมูตุ๋น", rice, groups: [no_veg, gravy, less_rice])
  item.("ข้าว", "ข้าวยำไก่แซ่บ", rice, groups: [no_yum, gravy, spicy])
  item.("ข้าว", "ข้าวคลุกกะปิ", rice, groups: [kapi, no_kapi, kapi_extra])
  item.("ข้าว", "ข้าวต้มทรงเครื่อง", [{"ธรรมดา", 50}], [])

  # กับข้าว ("ไม่มีข้าว")
  item.("กับข้าว", "ขาหมู", [{"เล็ก", 60}, {"ใหญ่", 120}], groups: [skin, no_veg, gravy])

  # GUESS: no options screen for these in the mockups.
  for name <- ~w(ไก่ต้ม ไก่ทอด ไก่ผสม ยำไก่แซ่บ) do
    item.("กับข้าว", name, [{"เล็ก", 50}, {"ใหญ่", 100}], [])
  end

  # เพิ่มเติม
  for {name, price} <- [{"ข้าวสวย", 10}, {"ข้าวมัน", 10}, {"กากเจียว", 20}, {"เกี๊ยวทอด", 20}] do
    item.("เพิ่มเติม", name, [{"ธรรมดา", price}], [])
  end

  item.("เพิ่มเติม", "ลูกชิ้นลวก", [{"30", 30}, {"40", 40}, {"50", 50}], [])

  # เครื่องดื่ม
  for name <-
        ~w(กาแฟ ชาไทย ชาเขียวนม นมชมพู ชามะนาว ชาเขียวมะนาว มะตูม กระเจี๊ยบ โอเลี้ยง อัญชันมะนาว ชาดำเย็น เก็กฮวย) do
    item.("เครื่องดื่ม", name, [{"ขวด", 20}, {"แก้ว", 25}], drink_group: "น้ำชง")
  end

  # GUESS: print: false for water and soft drinks (handed out at the counter).
  item.("เครื่องดื่ม", "น้ำเปล่า", [{"ขวด", 10}], drink_group: "น้ำเปล่า", print: false)

  item.("เครื่องดื่ม", "โค้ก", [{"ขวดแก้ว", 15}, {"กระป๋อง", 16}, {"แก้วใหญ่", 25}],
    drink_group: "น้ำอัดลม",
    print: false
  )

  for name <- ~w(โค้กซีโร่ เป๊ปซี่ แฟนต้าแดง แฟนต้าเขียว สไปรท์) do
    item.("เครื่องดื่ม", name, [{"กระป๋อง", 16}, {"แก้วใหญ่", 25}],
      drink_group: "น้ำอัดลม",
      print: false
    )
  end

  # ไอศกรีม
  cone = group.("ใส่", [required: true], ~w(ถ้วย โคน))

  flavor =
    group.(
      "รสชาติ",
      [multi: true],
      ~w(สตรอเบอร์รี ช็อกโกแลตชิพ ช็อกช็อกชิพ เรนโบว์ มะนาว กะทิ เผือก คุกกี้แอนด์ครีม ชาไทย)
    )

  # The round 2 kitchen ticket (0i-7) prints ice cream.
  item.("ไอศกรีม", "ไอศกรีม", [{"ราคาต่อลูก", 10}], groups: [cone, flavor])

  # ขนมถุง: "ขนมถุงไม่พิมพ์ (หยิบหน้าร้าน)" (0a-3). GUESS: the name ถุงใหญ่.
  item.("ขนมถุง", "ขนมถุง", [{"ถุงเล็ก", 30}, {"ถุงใหญ่", 35}], print: false)

  IO.puts("Seeded #{Repo.aggregate(Menu.Item, :count)} menu items.")
end
