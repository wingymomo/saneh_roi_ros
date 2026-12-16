defmodule SanehRoiRos.PrintingTest do
  # Not async: the printer is one named process.
  use SanehRoiRos.DataCase, async: false

  import SanehRoiRos.MenuFixtures
  import SanehRoiRos.PrintingHelpers

  alias Escpos.Transport.Buffer
  alias SanehRoiRos.Orders
  alias SanehRoiRos.Printing

  defp send_round(item_attrs) do
    table = Orders.get_table_by_number!(1)
    item = item_fixture(item_attrs)
    {:ok, _line} = Orders.add_line(table, item, hd(item.price_variants).id, %{})
    {:ok, round} = Orders.send_to_kitchen(table)
    round
  end

  test "a shop with no printer is told so rather than left waiting" do
    round = send_round(%{})

    refute Printing.available?()
    assert Printing.child_specs() == []
    assert Printing.print_round(round.id) == {:error, :no_printer}
  end

  test "the kitchen ticket of a round has what its header needs" do
    first = send_round(%{})
    second = send_round(%{})

    assert %{table_number: 1, round_number: 2, queue_no: queue_no, first_queue_no: first_no} =
             Orders.kitchen_ticket(second.id)

    assert {queue_no, first_no} == {second.queue_no, first.queue_no}
    assert Orders.kitchen_ticket(-1) == nil
  end

  @tag :pango
  test "a sent round prints its ticket" do
    agent = printing_to_memory()
    round = send_round(%{})

    assert Printing.available?()
    assert Printing.print_round(round.id) == :ok
    assert <<0x1B, ?@, _rest::binary>> = Buffer.contents(agent)
  end

  test "a round of counter items alone prints nothing" do
    agent = printing_to_memory()
    round = send_round(%{"print_to_kitchen" => "false"})

    assert Printing.print_round(round.id) == {:ok, :nothing_to_print}
    assert Buffer.contents(agent) == ""
  end

  test "a ticket that cannot be drawn is an error, not a crash" do
    printing_to_memory()
    round = send_round(%{})

    path = System.get_env("PATH")
    System.put_env("PATH", "")
    on_exit(fn -> System.put_env("PATH", path) end)

    assert Printing.print_round(round.id) == {:error, :render}
  end

  test "a printer process that is stuck is an error, not a crash" do
    printing_to_memory()
    round = send_round(%{})
    printer = Process.whereis(SanehRoiRos.Printing.Printer)
    Process.exit(printer, :kill)

    assert {:error, reason} = Printing.print_round(round.id)
    assert reason in [:no_printer, :disconnected]
  end

  test "a printer that keeps crashing is left down, and the rest goes on" do
    printing_to_memory()
    supervisor = Process.whereis(SanehRoiRos.Printing.Supervisor)
    ref = Process.monitor(supervisor)

    for _ <- 1..10 do
      if pid = Process.whereis(SanehRoiRos.Printing.Printer), do: Process.exit(pid, :kill)
      Process.sleep(5)
    end

    assert_receive {:DOWN, ^ref, :process, _pid, _reason}, 1_000
    refute Printing.available?()
    assert Printing.print_round(send_round(%{}).id) == {:error, :no_printer}
  end

  @tag :pango
  test "a printer that is off says so" do
    printer_switched_off()
    round = send_round(%{})

    assert Printing.print_round(round.id) == {:error, :disconnected}
    assert Printing.describe_error(:disconnected) =~ "เครื่องพิมพ์"
  end
end
