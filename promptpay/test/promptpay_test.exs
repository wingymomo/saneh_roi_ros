defmodule PromptpayTest do
  use ExUnit.Case, async: true

  doctest Promptpay

  # A Rabbit LINE Pay box: Thai QR Bill Payment (tag 30, AID A000000677010112)
  # plus the proprietary tag 39. CRC 571B. Scanned as the source of the
  # amount-rewritten payloads below.
  @line_pay "00020101021139760016A90000000000000001032000203CsB0314210001251619720413RabbitLINEPay0503MRC30740016A00000067701011201150135554009220410220LPM200000024436108750307LINEPay530376454040.005802TH62140710SPMC0000006304571B"
  @line_pay_ten_baht "00020101021239760016A90000000000000001032000203CsB0314210001251619720413RabbitLINEPay0503MRC30740016A00000067701011201150135554009220410220LPM200000024436108750307LINEPay5303764540510.005802TH62140710SPMC00000063042DE3"
  @line_pay_ten_baht_static "00020101021139760016A90000000000000001032000203CsB0314210001251619720413RabbitLINEPay0503MRC30740016A00000067701011201150135554009220410220LPM200000024436108750307LINEPay5303764540510.005802TH62140710SPMC000000630456C7"

  # Tag 39 is not TLV. Tag 39's value parses as TLV only part-way and is kept
  # raw. Two copies of tag 29. Tag 31 instead of 29. And the semantic rejects.
  @not_tlv "0002010102113908NOT-TLV!29370016A000000677010111011300668012345675802TH53037646304D1A4"
  @partial_tlv "00020101021139110002ABEXTRA29370016A000000677010111011300668012345675802TH53037646304C41E"
  @duplicate_merchant "00020101021129370016A0000006770101110113006680123456729370016A000000677010111011300668012345675802TH53037646304593C"
  @tag_31 "00020101021131200016A0000006770101115802TH53037646304319F"
  @usd "00020101021129370016A000000677010111011300668012345675802TH53038406304E938"
  @united_states "00020101021129370016A000000677010111011300668012345675802US530376463040D93"
  @bad_format "00020201021129370016A000000677010111011300668012345675802TH53037646304E842"
  @no_merchant "0002010102115802TH53037646304118B"

  @targets [
    "0801234567",
    "080-123-4567",
    "+66-89-123-4567",
    "1111111111111",
    "1-1111-11111-11-1",
    "0123456789012",
    "012345678901234",
    "000-000-0000"
  ]

  describe "phone number" do
    test "local phone number" do
      assert Promptpay.generate_payload("0801234567") ==
               "00020101021129370016A000000677010111011300668012345675802TH530376463046197"
    end

    test "dashed local phone number" do
      assert Promptpay.generate_payload("080-123-4567") ==
               "00020101021129370016A000000677010111011300668012345675802TH530376463046197"
    end

    test "dashed phone number" do
      assert Promptpay.generate_payload("+66-89-123-4567") ==
               "00020101021129370016A000000677010111011300668912345675802TH5303764630429C1"
    end
  end

  describe "national ID number" do
    test "national ID number" do
      assert Promptpay.generate_payload("1111111111111") ==
               "00020101021129370016A000000677010111021311111111111115802TH530376463047B5A"
    end

    test "dashed national ID number" do
      assert Promptpay.generate_payload("1-1111-11111-11-1") ==
               "00020101021129370016A000000677010111021311111111111115802TH530376463047B5A"
    end
  end

  describe "tax ID" do
    test "tax ID number" do
      assert Promptpay.generate_payload("0123456789012") ==
               "00020101021129370016A000000677010111021301234567890125802TH530376463040CBD"
    end
  end

  describe "eWallet ID" do
    test "eWallet ID" do
      assert Promptpay.generate_payload("012345678901234") ==
               "00020101021129390016A00000067701011103150123456789012345802TH530376463049781"
    end
  end

  describe "amount setting" do
    test "amount" do
      assert Promptpay.generate_payload("000-000-0000", amount: 4.22) ==
               "00020101021229370016A000000677010111011300660000000005802TH530376454044.226304E469"
    end

    test "integer amount" do
      assert Promptpay.generate_payload("0801234567", amount: 100) ==
               Promptpay.generate_payload("0801234567", amount: 100.0)
    end

    test "zero amount generates a static payload" do
      assert Promptpay.generate_payload("0801234567", amount: 0) ==
               Promptpay.generate_payload("0801234567")
    end

    test "amounts outside minor units keep the historical rendering" do
      assert Promptpay.generate_payload("0801234567", amount: 0.001) ==
               "00020101021229370016A000000677010111011300668012345675802TH530376454040.0063048450"

      assert Promptpay.generate_payload("0801234567", amount: -0.01) ==
               "00020101021229370016A000000677010111011300668012345675802TH53037645405-0.0163047D00"

      assert Promptpay.generate_payload("0801234567", amount: -4.22) ==
               "00020101021229370016A000000677010111011300668012345675802TH53037645405-4.22630417FF"

      assert Promptpay.generate_payload("0801234567", amount: 10_000_000_000) ==
               "00020101021229370016A000000677010111011300668012345675802TH5303764541410000000000.0063046AE2"
    end
  end

  describe "builder" do
    @targets [
      "0801234567",
      "080-123-4567",
      "+66-89-123-4567",
      "1111111111111",
      "1-1111-11111-11-1",
      "0123456789012",
      "012345678901234",
      "000-000-0000"
    ]

    for target <- @targets do
      test "static payload matches generate_payload for #{target}" do
        target = unquote(target)
        {:ok, qr} = Promptpay.new(target)

        assert Promptpay.to_payload(qr) == Promptpay.generate_payload(target)
      end

      test "put_amount matches generate_payload for #{target}" do
        target = unquote(target)
        {:ok, qr} = Promptpay.new(target)

        assert qr |> Promptpay.put_amount(422) |> Promptpay.to_payload() ==
                 Promptpay.generate_payload(target, amount: 4.22)
      end
    end

    @amounts [
      {1, 0.01},
      {10, 0.10},
      {100, 1.0},
      {422, 4.22},
      {1_000, 10},
      {10_000, 100},
      {10_000, 100.0}
    ]

    for {subunits, baht} <- @amounts do
      test "put_amount(#{subunits}) matches amount: #{baht}" do
        {:ok, qr} = Promptpay.new("0801234567")

        assert qr |> Promptpay.put_amount(unquote(subunits)) |> Promptpay.to_payload() ==
                 Promptpay.generate_payload("0801234567", amount: unquote(baht))
      end
    end

    test "a payload with no amount matches a zero amount" do
      {:ok, qr} = Promptpay.new("0801234567")

      assert Promptpay.to_payload(qr) == Promptpay.generate_payload("0801234567", amount: 0)
    end

    test "put_poi(:static) is what new/1 already builds" do
      {:ok, qr} = Promptpay.new("0801234567")

      assert qr |> Promptpay.put_poi(:static) |> Promptpay.to_payload() ==
               Promptpay.to_payload(qr)
    end

    test "put_poi(:static) after put_amount keeps the amount" do
      {:ok, qr} = Promptpay.new("0801234567")

      assert qr
             |> Promptpay.put_amount(422)
             |> Promptpay.put_poi(:static)
             |> Promptpay.to_payload() ==
               "00020101021129370016A000000677010111011300668012345675802TH530376454044.2263047E26"
    end

    test "put_poi(:dynamic) without an amount" do
      {:ok, qr} = Promptpay.new("0801234567")

      assert qr |> Promptpay.put_poi(:dynamic) |> Promptpay.to_payload() ==
               "00020101021229370016A000000677010111011300668012345675802TH530376463049E54"
    end

    test "put_poi replaces tag 01 in place" do
      {:ok, qr} = Promptpay.new("0801234567")

      payload =
        qr
        |> Promptpay.put_poi(:dynamic)
        |> Promptpay.put_poi(:static)
        |> Promptpay.put_poi(:dynamic)
        |> Promptpay.to_payload()

      assert payload ==
               "00020101021229370016A000000677010111011300668012345675802TH530376463049E54"
    end

    test "put_amount overwrites an existing amount" do
      {:ok, qr} = Promptpay.new("0801234567")

      payload =
        qr
        |> Promptpay.put_amount(422)
        |> Promptpay.put_amount(1_000)
        |> Promptpay.to_payload()

      assert payload == Promptpay.generate_payload("0801234567", amount: 10)
      assert payload =~ "540510.00"
      refute payload =~ "54044.22"
    end

    test "put_amount after put_poi(:static) is still dynamic" do
      {:ok, qr} = Promptpay.new("0801234567")

      assert qr
             |> Promptpay.put_poi(:static)
             |> Promptpay.put_amount(422)
             |> Promptpay.to_payload() ==
               Promptpay.generate_payload("0801234567", amount: 4.22)
    end

    test "the longest tag 54 amount is accepted" do
      {:ok, qr} = Promptpay.new("0801234567")
      payload = qr |> Promptpay.put_amount(999_999_999_999) |> Promptpay.to_payload()

      assert payload =~ "54139999999999.99"
    end

    test "new/1 rejects a non-string target" do
      assert Promptpay.new(123) == {:error, :invalid_target}
      assert Promptpay.new(nil) == {:error, :invalid_target}
      assert Promptpay.new(~c"0801234567") == {:error, :invalid_target}
    end

    test "new/1 rejects a target with no digits" do
      assert Promptpay.new("") == {:error, :invalid_target}
      assert Promptpay.new("abc") == {:error, :invalid_target}
      assert Promptpay.new("--") == {:error, :invalid_target}
    end

    test "generate_payload still renders a target with no digits" do
      payload =
        "00020101021129370016A000000677010111011300000000000005802TH530376463042D7A"

      assert Promptpay.generate_payload("") == payload
      assert Promptpay.generate_payload("abc") == payload
      assert Promptpay.generate_payload("--") == payload
    end

    test "invalid amounts raise ArgumentError" do
      {:ok, qr} = Promptpay.new("0801234567")

      for subunits <- [0, -1, -422, 1.5, 4.22, nil, "422", :amount] do
        assert_raise ArgumentError, fn -> Promptpay.put_amount(qr, subunits) end
      end

      assert_raise ArgumentError, fn -> Promptpay.put_amount(qr, 1_000_000_000_000) end
    end

    test "invalid points of initiation raise ArgumentError" do
      {:ok, qr} = Promptpay.new("0801234567")

      for poi <- [:once, :STATIC, "11", "12", 11, nil] do
        assert_raise ArgumentError, fn -> Promptpay.put_poi(qr, poi) end
      end
    end
  end

  describe "field order" do
    test "repeated amounts are overwritten in place and a stored CRC is recomputed" do
      promptpay = %Promptpay{
        fields: [
          {"00", "01"},
          {"01", "11"},
          {"29", [{"00", "A000000677010111"}, {"01", "0066801234567"}]},
          {"54", "1.00"},
          {"58", "TH"},
          {"53", "764"},
          {"54", "2.00"},
          {"63", "FFFF"}
        ]
      }

      assert promptpay |> Promptpay.put_amount(422) |> Promptpay.to_payload() ==
               "00020101021229370016A0000006770101110113006680123456754044.225802TH530376454044.2263041075"
    end

    test "a missing amount is inserted immediately after tag 53" do
      promptpay = %Promptpay{
        fields: [
          {"00", "01"},
          {"01", "11"},
          {"53", "764"},
          {"58", "TH"},
          {"62", [{"05", "REF1"}]}
        ]
      }

      assert promptpay |> Promptpay.put_amount(422) |> Promptpay.to_payload() ==
               "000201010212530376454044.225802TH62080504REF163040E6B"
    end

    test "a missing point of initiation is inserted immediately after tag 00" do
      promptpay = %Promptpay{fields: [{"00", "01"}, {"53", "764"}]}

      assert promptpay |> Promptpay.put_poi(:dynamic) |> Promptpay.to_payload() ==
               "0002010102125303764630490F1"
    end

    test "a template value may be nested fields or a raw string" do
      nested = %Promptpay{fields: [{"00", "01"}, {"39", [{"01", "ABC"}]}]}
      raw = %Promptpay{fields: [{"00", "01"}, {"39", "NOT-TLV"}]}

      assert Promptpay.to_payload(nested) == "00020139070103ABC6304089B"
      assert Promptpay.to_payload(raw) == "0002013907NOT-TLV6304281B"
    end
  end

  defp parse!(payload) do
    assert {:ok, promptpay} = Promptpay.parse(payload)
    promptpay
  end

  describe "parse/1" do
    test "round-trips every fixture, including generated payloads" do
      payloads =
        [
          @line_pay,
          @line_pay_ten_baht,
          @line_pay_ten_baht_static,
          @not_tlv,
          @partial_tlv,
          @duplicate_merchant,
          @tag_31
        ] ++
          Enum.map(@targets, &Promptpay.generate_payload/1) ++
          Enum.map(@targets, fn target -> Promptpay.generate_payload(target, amount: 4.22) end)

      for payload <- payloads do
        assert payload |> parse!() |> Promptpay.to_payload() == payload
      end
    end

    test "reads the LINE Pay box without merchant category, name, or city" do
      qr = parse!(@line_pay)

      assert Promptpay.fetch(qr, "01") == {:ok, "11"}
      assert Promptpay.fetch(qr, "53") == {:ok, "764"}
      assert Promptpay.fetch(qr, "54") == {:ok, "0.00"}
      assert Promptpay.fetch(qr, "58") == {:ok, "TH"}
      assert Promptpay.fetch(qr, "52") == :error
      assert Promptpay.fetch(qr, "59") == :error
      assert Promptpay.fetch(qr, "60") == :error

      assert {:ok, tag_39} = Promptpay.fetch(qr, "39")
      assert {"04", "RabbitLINEPay"} in tag_39
      assert {"05", "MRC"} in tag_39

      assert {:ok, tag_30} = Promptpay.fetch(qr, "30")
      assert {"00", "A000000677010112"} in tag_30
      assert {"03", "LINEPay"} in tag_30

      assert Promptpay.fetch(qr, "62") == {:ok, [{"07", "SPMC000000"}]}
    end

    test "keeps a nested template that is not TLV" do
      assert Promptpay.fetch(parse!(@not_tlv), "39") == {:ok, "NOT-TLV!"}
    end

    test "keeps a nested template that does not consume its whole value" do
      assert Promptpay.fetch(parse!(@partial_tlv), "39") == {:ok, "0002ABEXTRA"}
    end

    test "fetch returns the first of a repeated tag" do
      assert {:ok, merchant} = Promptpay.fetch(parse!(@duplicate_merchant), "29")
      assert {"01", "0066801234567"} in merchant
    end

    test "accepts a merchant account in tag 31" do
      assert {:ok, [{"00", "A000000677010111"}]} = Promptpay.fetch(parse!(@tag_31), "31")
    end

    test "accepts a lowercase crc" do
      lower = String.replace_suffix(@line_pay, "571B", "571b")
      assert lower |> parse!() |> Promptpay.to_payload() == @line_pay
    end

    test "rejects a bad crc" do
      bad = String.replace_suffix(@line_pay, "571B", "571C")
      assert Promptpay.parse(bad) == {:error, :invalid_crc}
    end

    test "rejects a payload with no crc" do
      without_crc = String.replace_suffix(@line_pay, "6304571B", "")
      assert Promptpay.parse(without_crc) == {:error, :invalid_crc}
    end

    test "rejects a truncated payload" do
      assert Promptpay.parse(binary_part(@line_pay, 0, byte_size(@line_pay) - 5)) ==
               {:error, :malformed}

      assert Promptpay.parse("0002010102") == {:error, :malformed}
      assert Promptpay.parse("") == {:error, :malformed}
      assert Promptpay.parse(nil) == {:error, :malformed}
    end

    test "rejects an over-long length" do
      assert Promptpay.parse("0002010199") == {:error, :malformed}
      assert Promptpay.parse("0099") == {:error, :malformed}
    end

    test "rejects a length that is not two digits" do
      assert Promptpay.parse("00AB01") == {:error, :malformed}
    end

    test "rejects the wrong format, currency, country, or a missing merchant account" do
      assert Promptpay.parse(@bad_format) == {:error, :invalid_payload}
      assert Promptpay.parse(@usd) == {:error, :invalid_payload}
      assert Promptpay.parse(@united_states) == {:error, :invalid_payload}
      assert Promptpay.parse(@no_merchant) == {:error, :invalid_payload}
    end
  end

  describe "put_amount/2 on a parsed payload" do
    test "sets 10.00 on the LINE Pay box and switches it to dynamic" do
      assert @line_pay |> parse!() |> Promptpay.put_amount(1000) |> Promptpay.to_payload() ==
               @line_pay_ten_baht
    end

    test "can keep the static point of initiation" do
      assert @line_pay
             |> parse!()
             |> Promptpay.put_amount(1000)
             |> Promptpay.put_poi(:static)
             |> Promptpay.to_payload() == @line_pay_ten_baht_static
    end

    test "leaves every other LINE Pay tag byte-identical" do
      payload = @line_pay |> parse!() |> Promptpay.put_amount(1000) |> Promptpay.to_payload()

      assert payload =~
               "39760016A90000000000000001032000203CsB0314210001251619720413RabbitLINEPay0503MRC"

      assert payload =~
               "30740016A00000067701011201150135554009220410220LPM200000024436108750307LINEPay"

      assert payload =~ "5802TH62140710SPMC000000"
    end

    test "writing the same amount twice is stable" do
      once =
        @line_pay_ten_baht |> parse!() |> Promptpay.put_amount(1000) |> Promptpay.to_payload()

      assert once == @line_pay_ten_baht
    end

    test "matches generate_payload for every parsed target" do
      for target <- @targets do
        assert target
               |> Promptpay.generate_payload(amount: 100)
               |> parse!()
               |> Promptpay.put_amount(422)
               |> Promptpay.to_payload() == Promptpay.generate_payload(target, amount: 4.22)
      end
    end
  end
end
