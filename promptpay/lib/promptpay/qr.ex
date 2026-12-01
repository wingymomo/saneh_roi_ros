defmodule Promptpay.QR do
  @moduledoc """
  Renders a PromptPay payload as a Thai QR Payment code.

  The image follows the Thai QR Payment display standard: a navy banner with
  the "Thai QR Payment" mark on top, the PromptPay logo below it, and then the
  QR code with the Thai QR icon at its center. The code is encoded with the
  highest error correction level so it still scans with the icon covering the
  middle.

  The marks are the public domain copies from Wikimedia Commons:
  [Thai QR Logo](https://commons.wikimedia.org/wiki/File:Thai_QR_Logo.svg) and
  [PromptPay logo](https://commons.wikimedia.org/wiki/File:PromptPay-logo.png).
  """

  @thai_qr_payment_path Path.expand("../../priv/thai_qr_payment.svg", __DIR__)
  @thai_qr_path Path.expand("../../priv/thai_qr.svg", __DIR__)
  @promptpay_path Path.expand("../../priv/promptpay.png", __DIR__)

  @external_resource @thai_qr_payment_path
  @external_resource @thai_qr_path
  @external_resource @promptpay_path

  # White-on-navy "Thai QR Payment" mark, drawn in a 3000 x 910 box.
  @thai_qr_payment File.read!(@thai_qr_payment_path)
  @thai_qr_payment_aspect 3000 / 910

  # Full color Thai QR icon, drawn in a 632 x 481 box at (137, 121).
  @thai_qr File.read!(@thai_qr_path)
  @thai_qr_box {137, 121, 632, 481}

  @promptpay "data:image/png;base64," <> Base.encode64(File.read!(@promptpay_path))
  @promptpay_aspect 320 / 108

  @navy "#0e3d67"

  # Blank modules required around the code by the QR specification.
  @quiet_zone 4

  @doc """
  Returns `payload` as a Thai QR Payment SVG document.

  The SVG is sized by its `viewBox` only, so it scales to whatever box it is
  placed in; it is a little taller than it is wide. One unit of the `viewBox`
  is one QR module.

  ## Examples

      iex> "0801234567" |> Promptpay.generate_payload() |> Promptpay.QR.svg()
      ...> |> String.starts_with?("<svg")
      true

  """
  @spec svg(String.t()) :: String.t()
  def svg(payload) when is_binary(payload) do
    %EQRCode.Matrix{matrix: matrix, modules: modules} = EQRCode.encode(payload, :h)

    # EQRCode pads the matrix with a blank border of its own; offset it so the
    # code itself sits exactly @quiet_zone modules from every edge.
    border = div(tuple_size(matrix) - modules, 2)

    width = modules + 2 * @quiet_zone
    banner_height = round(width * 0.19)

    mark_width = width * 0.5
    mark_height = mark_width / @thai_qr_payment_aspect
    mark_scale = mark_width / 3000

    # The PromptPay logo sits between the banner and the code; the code's own
    # quiet zone spaces it from the logo. The code starts on a whole module.
    logo_width = width * 0.4
    logo_height = logo_width / @promptpay_aspect
    logo_y = banner_height + 2
    code_y = ceil(logo_y + logo_height)
    height = code_y + width

    {icon_x, icon_y, icon_box_width, icon_box_height} = @thai_qr_box
    icon_width = modules * 0.12
    icon_height = icon_width * icon_box_height / icon_box_width
    icon_scale = icon_width / icon_box_width
    center_x = width / 2
    center_y = code_y + width / 2

    # The white plate behind the icon covers whole modules only, so no module
    # is left half hidden; it shares the code's parity to stay centered.
    plate_width = whole_modules(icon_width + 2, width)
    plate_height = whole_modules(icon_height + 2, width)

    """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 #{width} #{height}" shape-rendering="crispEdges">\
    <rect width="#{width}" height="#{height}" fill="#fff"/>\
    <rect width="#{width}" height="#{banner_height}" fill="#{@navy}"/>\
    <g transform="translate(#{n((width - mark_width) / 2)} #{n((banner_height - mark_height) / 2)}) scale(#{n(mark_scale, 6)})" shape-rendering="geometricPrecision">\
    #{@thai_qr_payment}</g>\
    <image x="#{n((width - logo_width) / 2)}" y="#{logo_y}" width="#{n(logo_width)}" height="#{n(logo_height)}" href="#{@promptpay}"/>\
    <path fill="#000" transform="translate(#{@quiet_zone - border} #{code_y + @quiet_zone - border})" d="#{modules_path(matrix)}"/>\
    <rect x="#{div(width - plate_width, 2)}" y="#{code_y + div(width - plate_height, 2)}" \
    width="#{plate_width}" height="#{plate_height}" fill="#fff"/>\
    <g transform="translate(#{n(center_x - icon_width / 2)} #{n(center_y - icon_height / 2)}) scale(#{n(icon_scale, 6)}) translate(#{-icon_x} #{-icon_y})" shape-rendering="geometricPrecision">\
    #{@thai_qr}</g>\
    </svg>\
    """
  end

  # One path for the whole code, a rectangle per run of dark modules in a row,
  # which keeps the SVG a few kilobytes instead of a rect per module.
  defp modules_path(matrix) do
    matrix
    |> Tuple.to_list()
    |> Enum.with_index()
    |> Enum.map_join(fn {row, y} ->
      row
      |> Tuple.to_list()
      |> Enum.with_index()
      |> Enum.chunk_by(fn {dark, _x} -> dark == 1 end)
      |> Enum.filter(fn [{dark, _x} | _] -> dark == 1 end)
      |> Enum.map_join(fn [{_, x} | _] = run ->
        "M#{x} #{y}h#{length(run)}v1h-#{length(run)}z"
      end)
    end)
  end

  # The smallest whole number of modules at least `size`, odd or even like `width`.
  defp whole_modules(size, width) do
    size = ceil(size)
    if rem(size, 2) == rem(width, 2), do: size, else: size + 1
  end

  defp n(number, decimals \\ 2) do
    number
    |> :erlang.float_to_binary(decimals: decimals)
    |> String.trim_trailing("0")
    |> String.trim_trailing(".")
  end
end
