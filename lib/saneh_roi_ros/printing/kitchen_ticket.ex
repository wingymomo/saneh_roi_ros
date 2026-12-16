defmodule SanehRoiRos.Printing.KitchenTicket do
  @moduledoc """
  ใบครัว: one round sent to the kitchen, as an ESC/POS byte stream.

  Laid out after the kitchen ticket mockups (0i-5, 0i-7, 0g3) and
  `docs/design-handoff/PRINT.md` §4, top to bottom:

    1. the queue number, the largest thing on the paper, with the table and
       round flush right of it
    2. on round 2+, a box saying it adds to the table's first round
    3. when it was sent, how many lines, how many go in a bag
    4. the lines eaten in the shop: name and size in bold, `×N` flush right,
       the options under it, a note in a bold box
    5. the lines going home under a black tab, boxed together
    6. how many lines, when it printed, and which lines the kitchen does not
       make (`print_to_kitchen: false`, picked up at the counter instead)

  Every line is drawn as pixels — see `SanehRoiRos.Printing.Raster` for why —
  so sizes are in dots on the 384 dot band, as PRINT.md gives them.
  """

  alias Escpos.Commands
  alias SanehRoiRos.Orders.OrderItem
  alias SanehRoiRos.Printing.Raster

  @shop_utc_offset 7 * 60 * 60

  # Type sizes, in dots.
  @queue_size 72
  @table_size 36
  @round_size 24
  @added_size 26
  @meta_size 24
  @group_size 24
  @item_size 32
  @quantity_size 34
  @option_size 30
  @note_size 28
  @bar_size 28

  # Air between a name and the quantity flush right of it, so a wrapped name
  # never touches its figure; and room the options leave on their right.
  @gap 16
  @option_right 40

  # Inside a box: its border, then this much paper before the text.
  @border 2
  @box_padding 8

  # Black around the takeaway label, either side of it.
  @tab_padding 12

  @typedoc "A round as `SanehRoiRos.Orders.kitchen_ticket/1` returns it."
  @type ticket() :: %{
          table_number: pos_integer(),
          queue_no: pos_integer(),
          round_number: pos_integer(),
          first_queue_no: pos_integer(),
          sent_at: DateTime.t(),
          lines: [OrderItem.t()]
        }

  @doc """
  Whether the ticket has anything for the kitchen to make. A round of only
  counter items (snacks, ice cream) prints nothing.
  """
  @spec printable?(ticket()) :: boolean()
  def printable?(%{lines: lines}), do: Enum.any?(lines, & &1.print_to_kitchen)

  @doc """
  Renders `ticket` into the byte stream that prints it.

  ## Options

    * `:font` - the font family every line is set in
    * `:cut` - `:partial` (the default), `:full` or `:none`. A partial cut
      leaves a tab holding the ticket on, so it doesn't drop on the floor;
      `:none` is for a printer without a cutter, and feeds the paper clear
      of the tear bar instead.
    * `:printed_at` - the time printed in the footer, defaults to now
  """
  @spec render(ticket(), keyword()) :: iodata()
  def render(ticket, opts \\ []) do
    [
      Commands.initialize_printer(),
      Commands.select_justification(0),
      ticket |> bands(opts) |> Enum.map(&Raster.to_escpos/1),
      finish(Keyword.get(opts, :cut, :partial))
    ]
  end

  @doc """
  Ends a page: a bottom margin, then the cut. `GS V` feeds the rest of the
  way from the print head to the cutter on its own; without a cutter the
  paper is fed past the tear bar.
  """
  @spec finish(:partial | :full | :none) :: iodata()
  def finish(:none), do: Commands.print_and_feed_lines(4)
  def finish(cut), do: [Commands.print_and_feed_lines(2), cut(cut)]

  @doc """
  The ticket as one band, for looking at it without putting it on paper.

      ticket |> KitchenTicket.preview() |> Raster.to_pbm() |> then(&File.write!("ticket.pbm", &1))
  """
  @spec preview(ticket(), keyword()) :: Raster.band()
  def preview(ticket, opts \\ []), do: ticket |> bands(opts) |> Enum.concat()

  # Each band goes to the printer as one raster image.
  defp bands(ticket, opts) do
    font = Keyword.get(opts, :font)
    printed_at = Keyword.get_lazy(opts, :printed_at, &DateTime.utc_now/0)

    {kitchen, counter} = Enum.split_with(ticket.lines, & &1.print_to_kitchen)
    {bagged, dine_in} = Enum.split_with(kitchen, & &1.takeaway)

    Enum.concat([
      [header(ticket, font), Raster.space(8)],
      added_to(ticket, font),
      [
        meta(ticket, kitchen, bagged, font),
        Raster.space(6),
        Raster.dashed_rule(),
        Raster.space(8)
      ],
      dine_in_group(dine_in, font),
      bag_group(bagged, font),
      [
        Raster.space(10),
        Raster.dashed_rule(),
        Raster.space(6),
        footer(kitchen, counter, printed_at, font)
      ]
    ])
  end

  # "#3" large on the left; "โต๊ะ 1" over "รอบ 1" on the right.
  defp header(ticket, font) do
    queue = text("##{ticket.queue_no}", font, @queue_size, bold: true)

    where =
      Raster.stack(
        [
          text("โต๊ะ #{ticket.table_number}", font, @table_size, bold: true),
          text("รอบ #{ticket.round_number}", font, @round_size, bold: true)
        ],
        align: :right
      )

    Raster.compose([{queue, 0}, {where, :right}], valign: :center)
  end

  defp added_to(%{round_number: 1}, _font), do: []

  defp added_to(ticket, font) do
    label =
      text("สั่งเพิ่ม · โต๊ะเดิม (รอบแรก ##{ticket.first_queue_no})", font, @added_size, bold: true)

    [
      [{label, :center}] |> Raster.compose(inset: box_inset(0)) |> Raster.frame(padding: 4),
      Raster.space(8)
    ]
  end

  defp meta(ticket, kitchen, bagged, font) do
    parts =
      [
        sent_time(ticket.sent_at),
        "#{length(kitchen)} รายการ",
        bagged != [] && "ใส่ถุง #{length(bagged)}",
        ticket.round_number > 1 && "พิมพ์เฉพาะของใหม่"
      ]
      |> Enum.filter(& &1)

    Raster.compose([{text(Enum.join(parts, " · "), font, @meta_size, width: Raster.dots()), 0}])
  end

  defp dine_in_group([], _font), do: []

  defp dine_in_group(lines, font) do
    [
      Raster.compose([{text("กินที่ร้าน", font, @group_size, bold: true), 0}]),
      Raster.space(4)
      | Enum.flat_map(lines, &line(&1, 0, font))
    ]
  end

  # The count in white on a black tab, the lines boxed under it. The tab
  # is only as wide as its label: a cheap thermal head can't fire a whole
  # 384 dot row at once, so a full-width bar printed streaky grey and its
  # white type filled in.
  defp bag_group([], _font), do: []

  defp bag_group(lines, font) do
    label = text("ใส่ถุงกลับบ้าน (#{length(lines)})", font, @bar_size, bold: true)
    tab = Raster.compose([{label |> pad(@tab_padding, 5) |> invert(), 0}])

    box =
      lines
      |> Enum.flat_map(&line(&1, box_inset(0), font))
      |> Enum.concat()
      |> Raster.frame(padding: 2)

    [Raster.space(10), tab, box]
  end

  defp pad({width, height, rows}, x, y) do
    width = width + 2 * x
    blank = List.duplicate(false, width)
    side = List.duplicate(false, x)
    rows = Enum.map(rows, &(side ++ &1 ++ side))
    {width, height + 2 * y, List.duplicate(blank, y) ++ rows ++ List.duplicate(blank, y)}
  end

  defp invert({width, height, rows}), do: {width, height, Raster.invert(rows)}

  # One line of the order: name and size with the quantity flush right, the
  # options under it, and its note in a box.
  defp line(%OrderItem{} = line, inset, font) do
    room = Raster.dots() - 2 * inset

    quantity =
      {quantity_width, _h, _rows} = text("×#{line.quantity}", font, @quantity_size, bold: true)

    name =
      [line.item_name, line.variant_name]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join(" ")
      |> text(font, @item_size, bold: true, width: room - quantity_width - @gap)

    Enum.concat([
      [Raster.space(6), Raster.compose([{name, 0}, {quantity, :right}], inset: inset)],
      options(line, inset, room, font),
      note(line, inset, room, font),
      [Raster.space(6)]
    ])
  end

  defp options(line, inset, room, font) do
    case OrderItem.options_text(line) do
      "" ->
        []

      options ->
        bitmap = text(options, font, @option_size, width: room - @option_right)
        [Raster.space(2), Raster.compose([{bitmap, 0}], inset: inset)]
    end
  end

  defp note(%OrderItem{note: note}, _inset, _room, _font) when note in [nil, ""], do: []

  defp note(%OrderItem{note: note}, inset, room, font) do
    inner = box_inset(inset)

    bitmap =
      text("★ หมายเหตุ: #{note}", font, @note_size, bold: true, width: room - 2 * (inner - inset))

    [
      Raster.space(6),
      [{bitmap, 0}] |> Raster.compose(inset: inner) |> Raster.frame(inset: inset, padding: 4)
    ]
  end

  defp footer(kitchen, counter, printed_at, font) do
    total =
      text("ทั้งหมด #{length(kitchen)} รายการ · พิมพ์ #{shop_time(printed_at)}", font, @meta_size)

    lines =
      case counter do
        [] ->
          [total]

        counter ->
          names = Enum.map_join(counter, " · ", &counter_name/1)
          [total, text("ไม่ขึ้นใบครัว (หยิบหน้าร้าน): #{names}", font, @meta_size, width: Raster.dots())]
      end

    Raster.compose([{Raster.stack(lines, gap: 2), 0}])
  end

  defp counter_name(%OrderItem{item_name: name, quantity: 1}), do: name
  defp counter_name(%OrderItem{item_name: name, quantity: quantity}), do: "#{name} ×#{quantity}"

  # Where text starts inside a box drawn `inset` dots from the edge.
  defp box_inset(inset), do: inset + @border + @box_padding

  defp sent_time(sent_at), do: shop_time(sent_at)

  defp shop_time(%DateTime{} = time) do
    time |> DateTime.add(@shop_utc_offset, :second) |> Calendar.strftime("%H:%M")
  end

  defp text(string, font, size, opts \\ []) do
    Raster.text(string, [font: font, size: size] ++ opts)
  end

  defp cut(:partial), do: Commands.select_cut_mode_and_cut_paper(66, 0)
  defp cut(:full), do: Commands.select_cut_mode_and_cut_paper(65, 0)
end
