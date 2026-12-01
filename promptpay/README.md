# Promptpay

Generates and rewrites [PromptPay](https://www.blognone.com/node/95133) QR code payloads.

An Elixir port of [promptpay-qr](https://github.com/dtinth/promptpay-qr) by dtinth
(MIT), extended so a static Thai QR that already exists — the code printed on a
LINE Pay box, for example — can be given a fixed amount. The payload follows
the EMV QR Code specification for merchant presented mode. Render the returned
string as a QR code to make it scannable by banking apps.

## Usage

`new/1` builds a tag 29 credit-transfer payload. `put_amount/2` and `put_poi/2`
adjust it, and `to_payload/1` serializes it with a CRC. The `%Promptpay{}`
struct is opaque.

```elixir
{:ok, qr} = Promptpay.new("0801234567")

# Static QR code — the payer enters the amount.
Promptpay.to_payload(qr)
#=> "00020101021129370016A000000677010111011300668012345675802TH530376463046197"

# Dynamic QR code. The amount is an integer of minor units: 422 = ฿4.22.
qr
|> Promptpay.put_amount(422)
|> Promptpay.to_payload()
#=> "00020101021229370016A000000677010111011300668012345675802TH530376454044.22630444FE"

# The same amount can still be presented as a static QR code.
qr
|> Promptpay.put_amount(422)
|> Promptpay.put_poi(:static)
|> Promptpay.to_payload()
#=> "00020101021129370016A000000677010111011300668012345675802TH530376454044.2263047E26"
```

`put_amount/2` formats the amount with integer `div` and `rem` (`1000` is
10.00) and writes tag 54. An existing amount is overwritten in place;
otherwise it is inserted immediately after the currency (tag 53). Setting an
amount also marks the QR dynamic (tag 01 is `"12"`). `put_poi/2` switches that
tag between `:static` (`"11"`) and `:dynamic` (`"12"`). A non-integer, zero,
negative, or too-long amount raises `ArgumentError`, as does a point of
initiation other than `:static` or `:dynamic`.

`generate_payload/2` is the same builder with the amount given in baht. It
returns the identical payload string:

```elixir
Promptpay.generate_payload("000-000-0000", amount: 4.22)
#=> "00020101021229370016A000000677010111011300660000000005802TH530376454044.226304E469"
```

To show it to a payer, render the payload as a Thai QR Payment code — an SVG
with the "Thai QR Payment" banner on top, the PromptPay logo below it, and the
Thai QR icon at the center of the QR code:

```elixir
"0801234567"
|> Promptpay.generate_payload(amount: 120)
|> Promptpay.QR.svg()
#=> "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=..."
```

The code uses the highest error correction level, so it still scans with the
icon covering its middle. The marks are the public domain copies from
Wikimedia Commons ([Thai QR Logo](https://commons.wikimedia.org/wiki/File:Thai_QR_Logo.svg),
[PromptPay logo](https://commons.wikimedia.org/wiki/File:PromptPay-logo.png)).

The target may be a phone number, a national ID / tax ID number, or an eWallet
ID. Non-digit characters (dashes, spaces, a leading `+`) are ignored, and the
target type is derived from the digit count:

| Digits     | Target type          |
| ---------- | -------------------- |
| 15 or more | eWallet ID           |
| 13 or 14   | National ID / tax ID |
| fewer      | Phone number         |

Phone numbers are normalized to 13 digits, with a leading `0` replaced by the
country code `66`. `new/1` returns `{:error, :invalid_target}` when the target
is not a string or contains no digits.

`generate_payload/2` always builds a tag 29 credit-transfer payload (AID
`A000000677010111`). A Thai QR Bill Payment code (tag 30, AID
`A000000677010112`) and a proprietary template such as Rabbit LINE Pay's tag 39
cannot be reconstructed from a phone or tax id. Parse the printed payload and
rewrite the amount instead.

## Rewriting a printed QR

`parse/1` reads a printed payload into the same `%Promptpay{}` struct `new/1`
builds, so `put_amount/2`, `put_poi/2` and `to_payload/1` work on it unchanged.
Fields keep their order, tags may repeat, and parsing then `to_payload/1` is
byte-identical. The CRC (tag 63, CRC-16/XMODEM) is checked strictly. The
payload must be format `"01"`, currency `"764"`, country `"TH"`, and carry a
merchant account in tag 29, 30, or 31. Tags 52, 59, and 60 are not required.

Nested templates are lenient: a value that is not itself TLV, which is how
some issuers fill tag 39, is kept as a raw string.

```elixir
{:ok, line_pay_box} = Promptpay.parse(payload)
Promptpay.fetch(line_pay_box, "54")
#=> {:ok, "0.00"}

line_pay_box |> Promptpay.put_amount(1000) |> Promptpay.to_payload()
#=> "000201010212...540510.00...63042DE3"

line_pay_box |> Promptpay.put_amount(1000) |> Promptpay.put_poi(:static) |> Promptpay.to_payload()
#=> "000201010211...540510.00...630456C7"
```

Every tag other than 01, 54 and the CRC stays byte-identical. A truncated
payload returns `{:error, :malformed}`, a bad checksum returns
`{:error, :invalid_crc}`, and a payload that is not a Thai baht merchant QR
returns `{:error, :invalid_payload}`.

## Installation

Add `promptpay` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:promptpay, path: "promptpay"}
  ]
end
```
