defmodule SanehRoiRos.Printing.RasterTest do
  use ExUnit.Case, async: true

  alias SanehRoiRos.Printing.Raster

  # A solid w×h block of ink.
  defp block(w, h), do: {w, h, List.duplicate(List.duplicate(true, w), h)}

  defp ink_columns(row),
    do: row |> Enum.with_index() |> Enum.filter(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))

  test "compose places bitmaps by left edge, flush right and centred" do
    [row] = Raster.compose([{block(2, 1), 3}, {block(4, 1), :right}])
    assert ink_columns(row) == [3, 4, 380, 381, 382, 383]

    [row] = Raster.compose([{block(4, 1), :center}])
    assert ink_columns(row) == [190, 191, 192, 193]
  end

  test "an inset keeps both edges clear" do
    [row] = Raster.compose([{block(1, 1), 0}, {block(1, 1), :right}], inset: 10)
    assert ink_columns(row) == [10, 373]
  end

  test "the band is as tall as its tallest bitmap, and can centre the others" do
    band = Raster.compose([{block(1, 4), 0}, {block(1, 2), 5}], valign: :center)

    assert length(band) == 4
    assert Enum.map(band, &Enum.at(&1, 5)) == [false, true, true, false]
  end

  test "a bitmap running off the right edge is clipped" do
    band = Raster.compose([{block(10, 1), 380}])
    assert Enum.all?(band, &(length(&1) == Raster.dots()))
  end

  test "stack aligns narrower bitmaps to the widest" do
    {width, height, rows} = Raster.stack([block(4, 1), block(2, 1)], align: :right, gap: 1)

    assert {width, height} == {4, 3}

    assert rows == [
             [true, true, true, true],
             [false, false, false, false],
             [false, false, true, true]
           ]
  end

  test "frame draws only the sides asked for, inside its inset" do
    band = Raster.compose([{block(1, 1), :center}], inset: 12)

    [top | rest] = Raster.frame(band, inset: 4, weight: 1, padding: 0)
    assert ink_columns(top) == Enum.to_list(4..379)
    assert rest |> hd() |> ink_columns() == [4, 191, 379]

    open_top = Raster.frame(band, sides: [:left, :right, :bottom], weight: 1, padding: 0)
    assert length(open_top) == 2
  end

  test "invert swaps ink and paper" do
    assert Raster.invert([[true, false]]) == [[false, true]]
  end

  test "dashed rules leave gaps" do
    [row] = Raster.dashed_rule(1, 2, 3)
    assert Enum.take(row, 6) == [true, true, false, false, false, true]
  end

  test "a band goes to the printer as one GS v 0 image of 48 bytes a row" do
    bytes = [[true | List.duplicate(false, 383)]] |> Raster.to_escpos() |> IO.iodata_to_binary()

    assert <<0x1D, ?v, ?0, 0, 48, 0, 1, 0, 0x80, rest::binary>> = bytes
    assert byte_size(rest) == 47
  end
end
