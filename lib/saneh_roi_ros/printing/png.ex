defmodule SanehRoiRos.Printing.PNG do
  @moduledoc """
  Decoder for the PNGs `pango-view` writes: 8 bit, truecolour, no interlacing.

  Only enough of the format to turn rendered text into ink. Anything else
  raises rather than guessing, since the only producer is under our control —
  see `SanehRoiRos.Printing.Raster`.
  """

  @signature <<0x89, "PNG\r\n", 0x1A, "\n">>
  @channels 3

  @typedoc "A bitmap: its size, and one list of `ink?` booleans per row."
  @type bitmap() :: {pos_integer(), pos_integer(), [[boolean()]]}

  @doc """
  Decodes `png` into `{width, height, rows}`, where each row is a list of
  booleans and `true` means ink.

  `threshold` is the luminance below which a pixel counts as ink.
  """
  @spec decode(binary(), 0..255) :: bitmap()
  def decode(png, threshold \\ 128)

  def decode(@signature <> chunks, threshold) do
    {header, data} = read_chunks(chunks, nil, [])

    %{width: width, height: height, bit_depth: 8, colour_type: 2, interlace: 0} = header

    rows =
      data
      |> Enum.reverse()
      |> IO.iodata_to_binary()
      |> :zlib.uncompress()
      |> unfilter(width, height)
      |> Enum.map(&ink(&1, threshold))

    {width, height, rows}
  end

  defp read_chunks(<<length::32, type::binary-size(4), rest::binary>>, header, data) do
    <<payload::binary-size(^length), _crc::32, tail::binary>> = rest

    case type do
      "IHDR" ->
        <<width::32, height::32, bit_depth, colour_type, _compression, _filter, interlace>> =
          payload

        header = %{
          width: width,
          height: height,
          bit_depth: bit_depth,
          colour_type: colour_type,
          interlace: interlace
        }

        read_chunks(tail, header, data)

      "IDAT" ->
        read_chunks(tail, header, [payload | data])

      "IEND" ->
        {header, data}

      _other ->
        read_chunks(tail, header, data)
    end
  end

  # Each scanline is prefixed with the filter that was applied to it, and is
  # reconstructed against the line above, so they have to be walked in order.
  defp unfilter(raw, width, height) do
    stride = width * @channels

    {rows, _previous} =
      Enum.map_reduce(1..height//1, {}, fn index, previous ->
        offset = (index - 1) * (stride + 1)
        <<_::binary-size(^offset), filter, line::binary-size(^stride), _::binary>> = raw
        row = unfilter_line(filter, :binary.bin_to_list(line), previous)
        {row, List.to_tuple(row)}
      end)

    rows
  end

  defp unfilter_line(filter, bytes, previous) do
    {reversed, _index} =
      Enum.reduce(bytes, {[], 0}, fn byte, {acc, index} ->
        # `left` comes back out of the row being built. It is held reversed,
        # so the byte one pixel to the left sits @channels - 1 positions in.
        left = if index >= @channels, do: Enum.at(acc, @channels - 1), else: 0
        upper_left = if index >= @channels, do: above(previous, index - @channels), else: 0
        value = reconstruct(filter, byte, left, above(previous, index), upper_left)
        {[value | acc], index + 1}
      end)

    Enum.reverse(reversed)
  end

  defp above(previous, index) when tuple_size(previous) > index, do: elem(previous, index)
  defp above(_previous, _index), do: 0

  defp reconstruct(0, byte, _a, _b, _c), do: byte
  defp reconstruct(1, byte, a, _b, _c), do: Bitwise.band(byte + a, 0xFF)
  defp reconstruct(2, byte, _a, b, _c), do: Bitwise.band(byte + b, 0xFF)
  defp reconstruct(3, byte, a, b, _c), do: Bitwise.band(byte + div(a + b, 2), 0xFF)
  defp reconstruct(4, byte, a, b, c), do: Bitwise.band(byte + paeth(a, b, c), 0xFF)

  defp paeth(a, b, c) do
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)

    cond do
      pa <= pb and pa <= pc -> a
      pb <= pc -> b
      true -> c
    end
  end

  defp ink(row, threshold) do
    row
    |> Enum.chunk_every(@channels)
    |> Enum.map(fn [r, g, b | _] -> div(r + g + b, 3) < threshold end)
  end
end
