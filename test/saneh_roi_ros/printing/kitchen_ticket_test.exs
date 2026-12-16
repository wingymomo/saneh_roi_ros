defmodule SanehRoiRos.Printing.KitchenTicketTest do
  use ExUnit.Case, async: true

  alias SanehRoiRos.Orders.OrderItem
  alias SanehRoiRos.Printing.KitchenTicket

  @moduletag :pango

  defp line(attrs) do
    struct!(
      %OrderItem{item_name: "น้ำตก", variant_name: "พิเศษ", quantity: 1, selections: []},
      attrs
    )
  end

  defp ticket(lines, attrs \\ %{}) do
    Map.merge(
      %{
        table_number: 1,
        queue_no: 3,
        round_number: 1,
        first_queue_no: 3,
        sent_at: ~U[2026-12-16 03:53:00Z],
        lines: lines
      },
      attrs
    )
  end

  test "is initialised, drawn as raster images and fed clear of the tear bar" do
    bytes =
      [line(%{selections: [%{"name" => "เส้นเล็ก", "quantity" => 1}]})]
      |> ticket()
      |> KitchenTicket.render()
      |> IO.iodata_to_binary()

    assert <<0x1B, ?@, 0x1B, ?a, 0, rest::binary>> = bytes
    assert length(:binary.matches(rest, <<0x1D, ?v, ?0, 0>>)) > 5
    # A partial cut by default, after a short bottom margin.
    assert String.ends_with?(bytes, <<0x1B, ?d, 2, 0x1D, ?V, 66, 0>>)
  end

  test "the cut can be full, or left out for a printer without a cutter" do
    render = fn cut ->
      [line(%{})] |> ticket() |> KitchenTicket.render(cut: cut) |> IO.iodata_to_binary()
    end

    assert String.ends_with?(render.(:full), <<0x1B, ?d, 2, 0x1D, ?V, 65, 0>>)

    uncut = render.(:none)
    assert String.ends_with?(uncut, <<0x1B, ?d, 4>>)
    refute uncut =~ <<0x1D, ?V>>
  end

  test "takeaway lines, notes and round 2 each take more paper" do
    plain = [line(%{})] |> ticket() |> KitchenTicket.preview() |> length()

    noted = [line(%{note: "ไม่ใส่ผัก"})] |> ticket() |> KitchenTicket.preview() |> length()

    bagged =
      [line(%{}), line(%{takeaway: true})] |> ticket() |> KitchenTicket.preview() |> length()

    round_two =
      [line(%{})]
      |> ticket(%{round_number: 2, queue_no: 7})
      |> KitchenTicket.preview()
      |> length()

    assert noted > plain
    assert bagged > plain
    assert round_two > plain
  end

  test "a round of counter items alone has nothing for the kitchen" do
    refute KitchenTicket.printable?(ticket([line(%{print_to_kitchen: false})]))
    assert KitchenTicket.printable?(ticket([line(%{}), line(%{print_to_kitchen: false})]))
  end
end
