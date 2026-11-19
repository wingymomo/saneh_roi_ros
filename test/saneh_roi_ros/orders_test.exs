defmodule SanehRoiRos.OrdersTest do
  # Not async: every test shares the shop's queue counter for the day.
  use SanehRoiRos.DataCase, async: false

  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Orders
  alias SanehRoiRos.Orders.OrderItem

  doctest OrderItem

  @today ~D[2026-11-18]

  setup do
    noodle = option_group_fixture(%{"name" => "เส้น"})

    meat =
      option_group_fixture(%{
        "name" => "เนื้อสัตว์",
        "required" => "false",
        "options" => %{
          "0" => %{"name" => "หมูสับ"},
          "1" => %{"name" => "ทะเล", "price_text" => "40 / 70"}
        }
      })

    egg =
      option_group_fixture(%{
        "name" => "ไข่",
        "multi" => "true",
        "required" => "false",
        "options" => %{"0" => %{"name" => "ไข่", "price_text" => "10"}}
      })

    item = item_fixture(option_group_ids: [noodle.id, meat.id, egg.id])
    [regular, special] = item.price_variants

    %{
      table: Orders.get_table_by_number!(1),
      other_table: Orders.get_table_by_number!(2),
      item: item,
      regular: regular,
      special: special,
      noodle: noodle,
      meat: meat,
      egg: egg
    }
  end

  defp picks(ctx, extra \\ %{}) do
    Map.merge(%{ctx.noodle.id => %{hd(ctx.noodle.options).id => 1}}, extra)
  end

  defp option(group, name), do: Enum.find(group.options, &(&1.name == name))

  test "the shop starts with 15 free tables" do
    plan = Orders.floor_plan()

    assert length(plan) == 15
    assert Enum.all?(plan, &(&1.queues == []))
  end

  describe "adding lines" do
    test "ทะเล with 3 eggs on พิเศษ costs 160", ctx do
      picks =
        picks(ctx, %{
          ctx.meat.id => %{option(ctx.meat, "ทะเล").id => 1},
          ctx.egg.id => %{option(ctx.egg, "ไข่").id => 3}
        })

      assert {:ok, line} = Orders.add_line(ctx.table, ctx.item, ctx.special.id, picks)
      assert line.unit_price == 160
      assert OrderItem.details(line) == "พิเศษ · เส้นเล็ก · ทะเล · ไข่ ×3"
    end

    test "no meat is allowed, but a required group is not skipped", ctx do
      assert {:ok, _line} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))

      assert {:error, {:missing, group}} =
               Orders.add_line(ctx.table, ctx.item, ctx.regular.id, %{})

      assert group.id == ctx.noodle.id
    end

    test "a sold-out item cannot be ordered", ctx do
      {:ok, item} = Menu.set_sold_out(ctx.item, true)

      assert {:error, :sold_out} = Orders.add_line(ctx.table, item, ctx.regular.id, picks(ctx))
    end

    test "the same choice raises the quantity; a different note is a new line", ctx do
      {:ok, first} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))
      {:ok, again} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))

      {:ok, other} =
        Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx), note: "แยกน้ำ")

      assert again.id == first.id
      assert again.quantity == 2
      assert other.id != first.id
    end

    test "lowering the quantity to 0 removes the line", ctx do
      {:ok, line} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))

      Orders.change_quantity(ctx.table, line.id, -1)

      assert ctx.table |> Orders.get_open_order() |> Orders.draft_lines() == []
    end

    test "a menu price change does not touch a saved line", ctx do
      {:ok, line} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))

      {:ok, _item} =
        Menu.update_item(ctx.item, %{
          "price_variants" => %{
            "0" => %{"id" => ctx.regular.id, "name" => "ธรรมดา", "price" => "99"},
            "1" => %{"id" => ctx.special.id, "name" => "พิเศษ", "price" => "109"}
          }
        })

      assert Repo.get!(OrderItem, line.id).unit_price == 50
    end
  end

  describe "sending to the kitchen" do
    test "every send takes the next queue number of the shop", ctx do
      {:ok, _} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))
      {:ok, first} = Orders.send_to_kitchen(ctx.table, @today)

      {:ok, _} = Orders.add_line(ctx.other_table, ctx.item, ctx.regular.id, picks(ctx))
      {:ok, second} = Orders.send_to_kitchen(ctx.other_table, @today)

      {:ok, _} = Orders.add_line(ctx.table, ctx.item, ctx.special.id, picks(ctx))
      {:ok, third} = Orders.send_to_kitchen(ctx.table, @today)

      assert [first.queue_no, second.queue_no, third.queue_no] == [1, 2, 3]

      plan = Map.new(Orders.floor_plan(), &{&1.number, &1.queues})
      assert plan[1] == [1, 3]
      assert plan[2] == [2]
    end

    test "queue numbers start again the next day", ctx do
      {:ok, _} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))
      {:ok, _} = Orders.send_to_kitchen(ctx.table, @today)

      {:ok, _} = Orders.add_line(ctx.table, ctx.item, ctx.special.id, picks(ctx))
      {:ok, next_day} = Orders.send_to_kitchen(ctx.table, Date.add(@today, 1))

      assert next_day.queue_no == 1
    end

    test "sending twice makes only one queue", ctx do
      {:ok, _} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))

      assert {:ok, %{queue_no: 1}} = Orders.send_to_kitchen(ctx.table, @today)
      assert {:ok, nil} = Orders.send_to_kitchen(ctx.table, @today)

      assert length(Orders.get_open_order(ctx.table).rounds) == 1
    end

    test "a second round holds only the new lines", ctx do
      {:ok, old} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))
      {:ok, _} = Orders.send_to_kitchen(ctx.table, @today)
      {:ok, new} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))
      {:ok, round} = Orders.send_to_kitchen(ctx.table, @today)

      order = Orders.get_open_order(ctx.table)

      assert new.id != old.id
      assert Enum.map(Orders.round_lines(order, round), & &1.id) == [new.id]
    end

    test "sent lines cannot be changed", ctx do
      {:ok, line} = Orders.add_line(ctx.table, ctx.item, ctx.regular.id, picks(ctx))
      {:ok, _} = Orders.send_to_kitchen(ctx.table, @today)

      Orders.change_quantity(ctx.table, line.id, -1)

      assert Repo.get!(OrderItem, line.id).quantity == 1
    end
  end
end
