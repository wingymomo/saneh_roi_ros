defmodule SanehRoiRos.Printing.Raster do
  @moduledoc """
  Text as pixels: rendering lines with Pango and shipping them to the printer
  as `GS v 0` raster images.

  Thermal printers draw text out of a character ROM, one single-byte code page
  at a time, and the cheap ones give every Thai vowel and tone mark a cell of
  its own instead of stacking it over its consonant, so ก๋วยเตี๋ยว comes out as
  gibberish. Sending pixels sidesteps the ROM altogether: `pango-view` shapes
  and rasterises the line, and the printer only has to put dots on paper.

  ## What it needs installed

    * `pango` — provides `pango-view`
    * `libthai` — gives Pango Thai word boundaries, so a long name wraps
      between words rather than mid-syllable
    * a font covering the menu, `#{"Noto Sans Thai"}` by default

  ## Layout

  Everything is measured in dots on a #{384} dot band — 58 mm paper at
  203 dpi. A *band* is a list of rows, each row a list of #{384} `ink?`
  booleans. `compose/2` lays bitmaps onto one band, `frame/2`, `invert/1` and
  the rules draw the boxes and bars of a kitchen ticket around bands, and
  `to_escpos/1` packs a band into the raster command.
  """

  alias Escpos.Commands
  alias SanehRoiRos.Printing.PNG

  @dots 384
  @row_bytes div(@dots, 8)

  @default_font "Noto Sans Thai"
  @default_size 24

  # Pango draws type anti-aliased, in greys; a pixel at least this dark is
  # inked. A thermal printer only has black and white dots, and cutting at
  # mid-grey (128) dropped the grey edges, leaving regular weight and tone
  # marks thin and broken. Counting the light greys as ink too keeps the
  # strokes whole.
  @ink_threshold 200

  @typedoc "A bitmap: its size, and one list of `ink?` booleans per row."
  @type bitmap() :: PNG.bitmap()

  @typedoc "Rows #{384} dots wide, ready to print."
  @type band() :: [[boolean()]]

  @typedoc """
  Where a bitmap sits on the band: a left edge in dots, or an alignment.
  """
  @type position() :: non_neg_integer() | :right | :center

  @doc "The font every line is set in unless one is configured."
  @spec default_font() :: String.t()
  def default_font, do: @default_font

  @doc "The printable width in dots: 58 mm paper at 203 dpi."
  @spec dots() :: pos_integer()
  def dots, do: @dots

  @doc """
  Renders `text` to a bitmap.

  ## Options

    * `:font` - the font family, defaults to `#{@default_font}`
    * `:size` - the type size in dots, defaults to `#{@default_size}`
    * `:bold` - set it in the family's bold face, defaults to `false`
    * `:width` - wrap the text at this many dots. Pango breaks on word
      boundaries, which is what keeps a long dish name on the paper.

  Raises when `pango-view` is missing or fails, since a ticket with a line
  silently left out is worse than one that was never printed.
  """
  @spec text(String.t(), keyword()) :: bitmap()
  def text(text, opts \\ []) do
    family = Keyword.get(opts, :font) || @default_font
    size = Keyword.get(opts, :size, @default_size)
    # Pango reads a style out of the description, so bold needs no separate
    # switch - and a family with no bold face is synthesised rather than
    # refused, which is fine on a printer this coarse.
    style = if Keyword.get(opts, :bold, false), do: " Bold", else: ""
    path = Path.join(System.tmp_dir!(), "ticket-#{System.unique_integer([:positive])}.png")

    wrap =
      case Keyword.get(opts, :width) do
        nil -> []
        width -> ["--width=#{width}", "--wrap=word-char"]
      end

    args =
      ["-q", "--pixels", "--margin=0", "--font=#{family}#{style} #{size}", "--text=#{text}"] ++
        wrap ++ ["-o", path]

    try do
      case System.cmd("pango-view", args, stderr_to_stdout: true) do
        {_output, 0} -> path |> File.read!() |> PNG.decode(@ink_threshold)
        {output, code} -> raise "pango-view exited #{code}: #{output}"
      end
    after
      File.rm(path)
    end
  end

  @doc """
  Lays bitmaps side by side onto one band.

  Each placement is `{bitmap, position}`. The band is as tall as the tallest
  bitmap on it, so a line can mix type sizes.

  ## Options

    * `:inset` - dots kept clear on both sides, for content inside a
      `frame/2`. A left edge counts from the inset and `:right` stops at it.
      Defaults to `0`.
    * `:valign` - `:top` (the default) or `:center`, where the shorter
      bitmaps sit against the tallest.
  """
  @spec compose([{bitmap(), position()}], keyword()) :: band()
  def compose(placements, opts \\ []) do
    inset = Keyword.get(opts, :inset, 0)
    valign = Keyword.get(opts, :valign, :top)
    height = placements |> Enum.map(fn {{_w, h, _rows}, _x} -> h end) |> Enum.max(fn -> 0 end)

    Enum.reduce(placements, blank(height), fn {{width, h, rows}, x}, canvas ->
      top = if valign == :center, do: div(height - h, 2), else: 0
      blit(canvas, rows, left_edge(x, width, inset), top)
    end)
  end

  defp left_edge(:right, width, inset), do: @dots - inset - width
  defp left_edge(:center, width, _inset), do: div(@dots - width, 2)
  defp left_edge(x, _width, inset) when is_integer(x), do: inset + x

  @doc """
  Stacks bitmaps one above the other into a single bitmap, as wide as the
  widest of them.

  ## Options

    * `:align` - `:left` (the default), `:right` or `:center`
    * `:gap` - dots between the bitmaps, defaults to `0`
  """
  @spec stack([bitmap()], keyword()) :: bitmap()
  def stack(bitmaps, opts \\ []) do
    align = Keyword.get(opts, :align, :left)
    gap = Keyword.get(opts, :gap, 0)
    width = bitmaps |> Enum.map(fn {w, _h, _rows} -> w end) |> Enum.max(fn -> 0 end)

    rows =
      bitmaps
      |> Enum.map(fn {w, _h, rows} ->
        pad = width - w

        {left, right} =
          case align do
            :left -> {0, pad}
            :right -> {pad, 0}
            :center -> {div(pad, 2), pad - div(pad, 2)}
          end

        Enum.map(rows, &(List.duplicate(false, left) ++ &1 ++ List.duplicate(false, right)))
      end)
      |> Enum.intersperse(List.duplicate(List.duplicate(false, width), gap))
      |> Enum.concat()

    {width, length(rows), rows}
  end

  defp blank(height), do: List.duplicate(List.duplicate(false, @dots), height)

  defp blit(canvas, rows, left, top) do
    # A bitmap wider than the band, or pushed off its left edge, is trimmed
    # here; `merge/3` then trims whatever still hangs off the right.
    {rows, left} =
      if left < 0, do: {Enum.map(rows, &Enum.drop(&1, -left)), 0}, else: {rows, left}

    padded = List.duplicate([], top) ++ rows
    padded = padded ++ List.duplicate([], max(length(canvas) - length(padded), 0))

    canvas
    |> Enum.zip(padded)
    |> Enum.map(fn {canvas_row, row} -> merge(canvas_row, row, left) end)
  end

  defp merge(canvas_row, [], _left), do: canvas_row

  defp merge(canvas_row, row, left) do
    {before, rest} = Enum.split(canvas_row, left)
    {under, tail} = Enum.split(rest, length(row))

    # zip_with stops at the shorter list, which is what clips a bitmap that
    # runs past the right margin.
    before ++ Enum.zip_with(under, row, &(&1 or &2)) ++ tail
  end

  @doc "A full-width solid rule, `weight` dots thick."
  @spec rule(pos_integer()) :: band()
  def rule(weight \\ 2), do: List.duplicate(List.duplicate(true, @dots), weight)

  @doc """
  A full-width dashed rule, `weight` dots thick, of `dash` dots of ink and
  `gap` dots of paper.
  """
  @spec dashed_rule(pos_integer(), pos_integer(), pos_integer()) :: band()
  def dashed_rule(weight \\ 2, dash \\ 8, gap \\ 6) do
    row = for x <- 0..(@dots - 1), do: rem(x, dash + gap) < dash
    List.duplicate(row, weight)
  end

  @doc "Blank vertical space, `height` dots tall."
  @spec space(non_neg_integer()) :: band()
  def space(height), do: blank(height)

  @doc """
  Draws a box around `band`.

  Compose what goes inside with an `:inset` of at least the box's own inset
  plus `weight`, or the border will run through it.

  ## Options

    * `:inset` - dots between the paper's edges and the box, defaults to `0`.
      A box inside another box sits inside its border.
    * `:weight` - the border's thickness in dots, defaults to `2`
    * `:padding` - blank rows between the border and the content, above and
      below, defaults to `4`
    * `:sides` - which sides to draw, defaults to
      `[:top, :right, :bottom, :left]`. A box hanging under a bar leaves out
      `:top`.
  """
  @spec frame(band(), keyword()) :: band()
  def frame(band, opts \\ []) do
    inset = Keyword.get(opts, :inset, 0)
    weight = Keyword.get(opts, :weight, 2)
    padding = Keyword.get(opts, :padding, 4)
    sides = Keyword.get(opts, :sides, [:top, :right, :bottom, :left])
    left? = :left in sides
    right? = :right in sides
    right_wall = @dots - inset - weight

    wall? = fn x ->
      (left? and x >= inset and x < inset + weight) or
        (right? and x >= right_wall and x < right_wall + weight)
    end

    walls = fn row ->
      row |> Enum.with_index() |> Enum.map(fn {ink, x} -> ink or wall?.(x) end)
    end

    edge_row = for x <- 0..(@dots - 1), do: x >= inset and x < @dots - inset
    edge = List.duplicate(edge_row, weight)

    Enum.concat([
      if(:top in sides, do: edge, else: []),
      Enum.map(space(padding) ++ band ++ space(padding), walls),
      if(:bottom in sides, do: edge, else: [])
    ])
  end

  @doc "Swaps ink and paper: white type on a black bar."
  @spec invert(band()) :: band()
  def invert(band), do: Enum.map(band, fn row -> Enum.map(row, &(not &1)) end)

  @doc "Packs a band into a `GS v 0` raster image."
  @spec to_escpos(band()) :: iodata()
  def to_escpos([]), do: []

  def to_escpos(band) do
    data = Enum.map(band, &pack_row/1)
    Commands.print_raster_bit_image(0, @row_bytes, length(band), List.flatten(data))
  end

  @doc """
  Writes a band as a binary PBM, for eyeballing a ticket without putting it
  on paper.
  """
  @spec to_pbm(band()) :: iodata()
  def to_pbm(band) do
    bytes = band |> Enum.map(&pack_row/1) |> List.flatten() |> :binary.list_to_bin()
    ["P4\n#{@dots} #{length(band)}\n", bytes]
  end

  defp pack_row(row) do
    row
    |> Enum.chunk_every(8, 8, List.duplicate(false, 8))
    |> Enum.map(fn bits ->
      Enum.reduce(bits, 0, fn ink, byte ->
        Bitwise.bor(Bitwise.bsl(byte, 1), if(ink, do: 1, else: 0))
      end)
    end)
  end
end
