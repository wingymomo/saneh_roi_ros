defmodule Promptpay do
  @moduledoc """
  Generates and rewrites [PromptPay](https://www.blognone.com/node/95133) QR payloads.

  This is an Elixir port of [promptpay-qr](https://github.com/dtinth/promptpay-qr),
  extended so an existing static Thai QR — the code printed on a LINE Pay box,
  for example — can be given a fixed amount without being rebuilt from a phone
  or tax id.

  The payload follows the EMV QR Code specification for merchant presented mode.
  Render the returned string as a QR code to make it scannable by banking apps.

  Build a payload with `new/1`, adjust it with `put_amount/2` and `put_poi/2`,
  then serialize it with `to_payload/1`. `generate_payload/2` uses that same
  builder with the amount given in baht. The `%Promptpay{}` struct is opaque.

  `new/1` only builds a tag 29 credit transfer. A bill-payment code (tag 30,
  AID `A000000677010112`) plus a proprietary template such as Rabbit LINE Pay's
  tag 39 cannot be rebuilt that way, so `parse/1` reads the printed payload into
  the same struct and the same `put_amount/2` rewrites its amount.

  ## Examples

      iex> Promptpay.generate_payload("0801234567")
      "00020101021129370016A000000677010111011300668012345675802TH530376463046197"

      iex> Promptpay.generate_payload("000-000-0000", amount: 4.22)
      "00020101021229370016A000000677010111011300660000000005802TH530376454044.226304E469"

      iex> {:ok, qr} = Promptpay.new("0801234567")
      iex> qr |> Promptpay.put_amount(422) |> Promptpay.to_payload()
      "00020101021229370016A000000677010111011300668012345675802TH530376454044.22630444FE"

  """

  import Bitwise

  @id_payload_format "00"
  @id_poi_method "01"
  @id_merchant_information_bot "29"
  @id_transaction_currency "53"
  @id_transaction_amount "54"
  @id_country_code "58"
  @id_crc "63"

  @payload_format_emv_qrcps_merchant_presented_mode "01"
  @poi_method_static "11"
  @poi_method_dynamic "12"
  @merchant_information_template_id_guid "00"
  @bot_id_merchant_phone_number "01"
  @bot_id_merchant_tax_id "02"
  @bot_id_merchant_ewallet_id "03"
  @guid_promptpay "A000000677010111"
  @transaction_currency_thb "764"
  @country_code_th "TH"

  # PromptPay credit transfer (29), bill payment (30), and the third merchant
  # account slot some issuers use (31). At least one must be present.
  @merchant_account_tags [@id_merchant_information_bot, "30", "31"]

  # Tag 54 is `ans..13` in the EMV merchant-presented specification.
  @amount_max_bytes 13
  @satang_per_baht 100

  # Order-preserving TLV. A value is a string, or a nested field list when the
  # tag is a template (tag 29, for example). Tags may repeat. `parse/1` keeps a
  # template that is not valid TLV as its raw string.
  defstruct fields: []

  @typedoc """
  Opaque PromptPay payload. Build one with `new/1` or `parse/1`.
  """
  @opaque t :: %__MODULE__{fields: [field()]}

  @type field :: {String.t(), String.t() | [field()]}

  @typedoc """
  Options for `generate_payload/2`.

    * `:amount` - the transaction amount in THB. When given (and non-zero), the
      payload becomes a dynamic (one time) QR code with the amount embedded.
      Otherwise a static QR code is generated and the payer enters the amount.

  """
  @type option :: {:amount, number()}

  @doc """
  Builds a tag 29 credit-transfer payload for `target`.

  `target` may be a phone number, a national ID / tax ID number, or an e-Wallet
  ID. Any non-digit character (dashes, spaces, a leading `+`) is ignored, so
  `"080-123-4567"` and `"0801234567"` produce the same payload.

  The target type is derived from the number of digits: 15 or more is an
  eWallet ID, 13 or 14 is a national ID / tax ID, and anything shorter is a
  phone number. Phone numbers are normalized to 13 digits, with a leading `0`
  replaced by the country code `66`.

  The payload is static (tag 01 is `"11"`) and has no amount. Returns
  `{:error, :invalid_target}` when `target` is not a string, or when it
  contains no digits.

  ## Examples

      iex> {:ok, qr} = Promptpay.new("0801234567")
      iex> Promptpay.to_payload(qr)
      "00020101021129370016A000000677010111011300668012345675802TH530376463046197"

      iex> Promptpay.new(123)
      {:error, :invalid_target}

      iex> Promptpay.new("")
      {:error, :invalid_target}

  """
  @spec new(term()) :: {:ok, t()} | {:error, :invalid_target}
  def new(target) when is_binary(target) do
    case sanitize_target(target) do
      "" -> {:error, :invalid_target}
      digits -> {:ok, build(digits)}
    end
  end

  def new(_target), do: {:error, :invalid_target}

  @doc """
  Parses a merchant-presented Thai QR `payload`.

  The fields are kept in order, tags may repeat, and template values (merchant
  accounts, additional data, and the other structured EMV ids) are parsed the
  same way when they are valid TLV. A nested value that is not TLV, such as a
  proprietary tag 39 some issuers emit, is kept as a raw string and does not
  fail the payload. `to_payload/1` on the result writes the same bytes back.

  The CRC (tag 63) is checked strictly. A payload that is cut off or whose
  length fields do not fit returns `{:error, :malformed}`. A payload that parses
  but whose CRC does not match returns `{:error, :invalid_crc}`.

  Beyond the checksum, the payload must be EMV format `"01"` (tag 00), Thai
  baht (tag 53 is `"764"`), country `"TH"` (tag 58), and carry at least one
  merchant account in tags 29, 30, or 31. Merchant category, name, and city
  (tags 52, 59, and 60) are not required — a LINE Pay box has none of them.
  Anything else returns `{:error, :invalid_payload}`.

  ## Examples

      iex> {:ok, qr} = Promptpay.parse(Promptpay.generate_payload("0801234567"))
      iex> qr |> Promptpay.put_amount(422) |> Promptpay.to_payload()
      "00020101021229370016A000000677010111011300668012345675802TH530376454044.22630444FE"

      iex> Promptpay.parse("0005AB")
      {:error, :malformed}

      iex> Promptpay.parse("000201")
      {:error, :invalid_crc}

  """
  @spec parse(term()) :: {:ok, t()} | {:error, :malformed | :invalid_crc | :invalid_payload}
  def parse(payload) when is_binary(payload) and payload != "" do
    with {:ok, fields} <- parse_fields(payload),
         :ok <- validate_crc(payload, fields),
         :ok <- validate_payload(fields) do
      {:ok, %__MODULE__{fields: fields}}
    end
  end

  def parse(_payload), do: {:error, :malformed}

  @doc """
  Returns the first value stored under top-level `tag`.

  A template is returned as a list of `{tag, value}` pairs, or as its raw
  string when it is not valid TLV. Later copies of a repeated tag are ignored.
  Returns `:error` when `tag` is absent.

  ## Examples

      iex> {:ok, qr} = Promptpay.new("0801234567")
      iex> Promptpay.fetch(qr, "58")
      {:ok, "TH"}
      iex> Promptpay.fetch(qr, "54")
      :error

  """
  @spec fetch(t(), String.t()) :: {:ok, String.t() | [field()]} | :error
  def fetch(%__MODULE__{fields: fields}, tag) when is_binary(tag) do
    fetch_field(fields, tag)
  end

  @doc """
  Sets the transaction amount to `subunits` of the currency's minor unit.

  `1000` is 10.00 in a two-decimal currency such as Thai baht. The amount is
  formatted with `div` and `rem` (never via a float) and written to tag 54.
  An existing tag 54 is overwritten in place. When the payload has none, the
  amount is inserted immediately after tag 53. Tag 01 is set to `"12"`
  (dynamic), the same way `generate_payload/2` behaves when an amount is given.

  Raises `ArgumentError` when `subunits` is not an integer, is zero, is
  negative, or formats to more than 13 characters (the EMV limit for tag 54).

  ## Examples

      iex> {:ok, qr} = Promptpay.new("0801234567")
      iex> qr |> Promptpay.put_amount(422) |> Promptpay.to_payload()
      "00020101021229370016A000000677010111011300668012345675802TH530376454044.22630444FE"

      iex> {:ok, qr} = Promptpay.new("0801234567")
      iex> qr |> Promptpay.put_amount(1_000) |> Promptpay.to_payload()
      "00020101021229370016A000000677010111011300668012345675802TH5303764540510.00630431BF"

  """
  @spec put_amount(t(), pos_integer()) :: t()
  def put_amount(%__MODULE__{} = promptpay, subunits)
      when is_integer(subunits) and subunits > 0 do
    put_formatted_amount(promptpay, format_subunits!(subunits))
  end

  def put_amount(%__MODULE__{}, subunits) do
    raise ArgumentError,
          "expected a positive integer of minor units (1000 = 10.00), got: #{inspect(subunits)}"
  end

  @doc """
  Sets the point of initiation method.

  `:static` writes tag 01 as `"11"` and `:dynamic` writes `"12"`. An existing
  tag 01 is overwritten in place. When the tag is absent it is inserted
  immediately after tag 00. Raises `ArgumentError` for any other value.

  ## Examples

      iex> {:ok, qr} = Promptpay.new("0801234567")
      iex> qr |> Promptpay.put_amount(422) |> Promptpay.put_poi(:static) |> Promptpay.to_payload()
      "00020101021129370016A000000677010111011300668012345675802TH530376454044.2263047E26"

  """
  @spec put_poi(t(), :static | :dynamic) :: t()
  def put_poi(%__MODULE__{} = promptpay, poi) when poi in [:static, :dynamic] do
    value = if poi == :static, do: @poi_method_static, else: @poi_method_dynamic
    update_fields(promptpay, &put_field(&1, @id_poi_method, value, @id_payload_format))
  end

  def put_poi(%__MODULE__{}, poi) do
    raise ArgumentError, "expected :static or :dynamic, got: #{inspect(poi)}"
  end

  @doc """
  Serializes `promptpay` and appends a freshly computed CRC.

  Tag 63 is CRC-16 with polynomial `0x1021` seeded with `0xFFFF`. A CRC
  already stored on the payload is discarded before the new one is appended.

  ## Examples

      iex> {:ok, qr} = Promptpay.new("+66-89-123-4567")
      iex> Promptpay.to_payload(qr)
      "00020101021129370016A000000677010111011300668912345675802TH5303764630429C1"

  """
  @spec to_payload(t()) :: String.t()
  def to_payload(%__MODULE__{fields: fields}) do
    fields = drop_tag(fields, @id_crc)
    data = serialize(fields) <> @id_crc <> "04"
    serialize(fields ++ [{@id_crc, format_crc(crc16_xmodem(data))}])
  end

  @doc """
  Generates a PromptPay payload for `target`.

  `target` may be a phone number, a national ID / tax ID number, or an eWallet
  ID. Any non-digit character (dashes, spaces, a leading `+`) is ignored, so
  `"080-123-4567"` and `"0801234567"` produce the same payload.

  The target type is derived from the number of digits: 15 or more is an
  eWallet ID, 13 or 14 is a national ID / tax ID, and anything shorter is a
  phone number. Phone numbers are normalized to 13 digits, with a leading `0`
  replaced by the country code `66`.

  This uses the same private builder as `new/1`, then `put_amount/2` and
  `to_payload/1`. `:amount` is in baht; `put_amount/2` takes that same amount
  in minor units (`amount: 4.22` is `put_amount(422)`). A target with no digits
  is still rendered here; `new/1` rejects it.

  ## Examples

      iex> Promptpay.generate_payload("+66-89-123-4567")
      "00020101021129370016A000000677010111011300668912345675802TH5303764630429C1"

      iex> Promptpay.generate_payload("1-1111-11111-11-1")
      "00020101021129370016A000000677010111021311111111111115802TH530376463047B5A"

      iex> Promptpay.generate_payload("012345678901234")
      "00020101021129390016A00000067701011103150123456789012345802TH530376463049781"

  """
  @spec generate_payload(String.t(), [option()]) :: String.t()
  def generate_payload(target, opts \\ []) when is_binary(target) do
    promptpay = build(sanitize_target(target))
    amount = Keyword.get(opts, :amount)

    promptpay =
      if amount?(amount) do
        embed_amount(promptpay, amount)
      else
        promptpay
      end

    to_payload(promptpay)
  end

  defp build(digits) do
    target_type =
      cond do
        byte_size(digits) >= 15 -> @bot_id_merchant_ewallet_id
        byte_size(digits) >= 13 -> @bot_id_merchant_tax_id
        true -> @bot_id_merchant_phone_number
      end

    %__MODULE__{
      fields: [
        {@id_payload_format, @payload_format_emv_qrcps_merchant_presented_mode},
        {@id_poi_method, @poi_method_static},
        {@id_merchant_information_bot,
         [
           {@merchant_information_template_id_guid, @guid_promptpay},
           {target_type, format_target(digits)}
         ]},
        {@id_country_code, @country_code_th},
        {@id_transaction_currency, @transaction_currency_thb}
      ]
    }
  end

  defp put_formatted_amount(%__MODULE__{} = promptpay, amount) do
    promptpay
    |> put_poi(:dynamic)
    |> update_fields(&put_field(&1, @id_transaction_amount, amount, @id_transaction_currency))
  end

  defp update_fields(%__MODULE__{fields: fields} = promptpay, fun) do
    %{promptpay | fields: fun.(fields)}
  end

  # Overwrite every copy of `tag` where it already stands. Otherwise insert one
  # directly after the first `anchor` (tag 54 follows tag 53, tag 01 follows
  # tag 00). Tags may repeat, so an amount is never left stale.
  defp put_field(fields, tag, value, anchor) do
    if Enum.any?(fields, &match?({^tag, _value}, &1)) do
      Enum.map(fields, fn
        {^tag, _current} -> {tag, value}
        field -> field
      end)
    else
      insert_after(fields, anchor, {tag, value})
    end
  end

  defp insert_after(fields, anchor, new_field) do
    {leading, rest} = Enum.split_while(fields, fn {tag, _value} -> tag != anchor end)

    case rest do
      [found | trailing] -> leading ++ [found, new_field | trailing]
      [] -> fields ++ [new_field]
    end
  end

  defp drop_tag(fields, tag), do: Enum.reject(fields, &match?({^tag, _value}, &1))

  defp format_subunits!(subunits) do
    baht = div(subunits, @satang_per_baht)
    satang = rem(subunits, @satang_per_baht)

    amount =
      Integer.to_string(baht) <> "." <> String.pad_leading(Integer.to_string(satang), 2, "0")

    if byte_size(amount) > @amount_max_bytes do
      raise ArgumentError, "amount #{amount} is longer than #{@amount_max_bytes} characters"
    else
      amount
    end
  end

  defp embed_amount(promptpay, amount) do
    put_formatted_amount(promptpay, format_amount(amount))
  end

  defp serialize(fields), do: Enum.map_join(fields, &encode_field/1)

  defp encode_field({id, value}) when is_list(value), do: f(id, serialize(value))
  defp encode_field({id, value}) when is_binary(value), do: f(id, value)

  # Encodes a single field as ID + two digit length + value.
  defp f(id, value) do
    id <> String.pad_leading(to_string(byte_size(value)), 2, "0") <> value
  end

  defp parse_fields(<<>>), do: {:ok, []}

  defp parse_fields(<<tag::binary-size(2), length::binary-size(2), rest::binary>>) do
    with {:ok, len} <- parse_length(length),
         <<value::binary-size(^len), rest::binary>> <- rest,
         {:ok, fields} <- parse_fields(rest) do
      {:ok, [{tag, decode_value(tag, value)} | fields]}
    else
      _other -> {:error, :malformed}
    end
  end

  defp parse_fields(_payload), do: {:error, :malformed}

  defp parse_length(<<a, b>>) when a in ?0..?9 and b in ?0..?9,
    do: {:ok, (a - ?0) * 10 + (b - ?0)}

  defp parse_length(_length), do: :error

  # Merchant-account, additional-data, language, and unreserved templates.
  # Tag 63 is the CRC and is never nested. A template whose bytes are not
  # TLV is returned unchanged so one proprietary field cannot reject the QR.
  defp decode_value(tag, value) do
    with true <- template?(tag),
         {:ok, nested} <- parse_fields(value) do
      nested
    else
      _other -> value
    end
  end

  defp template?("62"), do: true
  defp template?("64"), do: true

  defp template?(tag) do
    case Integer.parse(tag) do
      {id, ""} -> id in 26..51 or id in 65..99
      _other -> false
    end
  end

  # The CRC must be the last field, written as `6304` + four hex digits, and
  # must match everything before those four digits.
  defp validate_crc(payload, fields) do
    data_size = byte_size(payload) - 4

    with {@id_crc, <<_::binary-size(4)>> = crc} <- List.last(fields),
         <<data::binary-size(^data_size), ^crc::binary>> <- payload,
         true <- String.ends_with?(data, @id_crc <> "04"),
         true <- format_crc(crc16_xmodem(data)) == String.upcase(crc) do
      :ok
    else
      _other -> {:error, :invalid_crc}
    end
  end

  defp validate_payload(fields) do
    with :ok <-
           require_value(
             fields,
             @id_payload_format,
             @payload_format_emv_qrcps_merchant_presented_mode
           ),
         :ok <- require_value(fields, @id_transaction_currency, @transaction_currency_thb),
         :ok <- require_value(fields, @id_country_code, @country_code_th) do
      require_merchant(fields)
    end
  end

  defp require_value(fields, tag, expected) do
    case fetch_field(fields, tag) do
      {:ok, ^expected} -> :ok
      _other -> {:error, :invalid_payload}
    end
  end

  defp require_merchant(fields) do
    if Enum.any?(fields, fn {tag, _value} -> tag in @merchant_account_tags end) do
      :ok
    else
      {:error, :invalid_payload}
    end
  end

  defp fetch_field(fields, tag) do
    Enum.find_value(fields, :error, fn
      {^tag, value} -> {:ok, value}
      _field -> nil
    end)
  end

  defp sanitize_target(id), do: String.replace(id, ~r/[^0-9]/, "")

  defp format_target(numbers) when byte_size(numbers) >= 13, do: numbers

  defp format_target(numbers) do
    numbers
    |> String.replace(~r/^0/, "66")
    |> String.pad_leading(13, "0")
  end

  defp amount?(nil), do: false
  defp amount?(amount), do: amount != 0

  defp format_amount(amount), do: :erlang.float_to_binary(amount * 1.0, decimals: 2)

  defp format_crc(crc) do
    crc
    |> Integer.to_string(16)
    |> String.upcase()
    |> String.pad_leading(4, "0")
  end

  # CRC-16 with the XMODEM polynomial (0x1021) seeded with 0xFFFF.
  defp crc16_xmodem(data, crc \\ 0xFFFF)

  defp crc16_xmodem(<<>>, crc), do: crc

  defp crc16_xmodem(<<byte, rest::binary>>, crc) do
    crc16_xmodem(rest, crc16_byte(bxor(crc, byte <<< 8), 8))
  end

  defp crc16_byte(crc, 0), do: crc

  defp crc16_byte(crc, bits) do
    crc =
      if (crc &&& 0x8000) == 0 do
        crc <<< 1
      else
        bxor(crc <<< 1, 0x1021)
      end

    crc16_byte(crc &&& 0xFFFF, bits - 1)
  end
end
