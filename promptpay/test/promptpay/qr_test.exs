defmodule Promptpay.QRTest do
  use ExUnit.Case, async: true

  doctest Promptpay.QR

  @payload Promptpay.generate_payload("0801234567", amount: 120)

  test "is a standalone SVG sized by its viewBox" do
    svg = Promptpay.QR.svg(@payload)

    assert svg =~ ~r/^<svg xmlns="http:\/\/www.w3.org\/2000\/svg" viewBox="0 0 [\d.]+ [\d.]+"/
    assert String.ends_with?(svg, "</svg>")
  end

  test "is taller than wide to make room for the banner" do
    [_, width, height] =
      Regex.run(~r/viewBox="0 0 ([\d.]+) ([\d.]+)"/, Promptpay.QR.svg(@payload))

    {width, ""} = Float.parse(width)
    {height, ""} = Float.parse(height)

    assert height > width
  end

  test "carries the Thai QR Payment banner" do
    svg = Promptpay.QR.svg(@payload)

    assert svg =~ ~s(fill="#0e3d67")
    assert svg =~ ~s(fill="#00a796")
  end

  test "leaves the middle of the code plain, with no icon over it" do
    svg = Promptpay.QR.svg(@payload)

    # The code's modules are the last thing drawn: nothing covers them.
    assert svg =~ ~r{<path fill="#000" [^>]*/></svg>$}
  end

  test "differs for different payloads" do
    refute Promptpay.QR.svg(@payload) ==
             Promptpay.QR.svg(Promptpay.generate_payload("0801234567"))
  end
end
