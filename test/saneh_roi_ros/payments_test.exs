defmodule SanehRoiRos.PaymentsTest do
  # Rewrites the :promptpay application env, so it cannot run alongside others.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias SanehRoiRos.Payments

  # A Rabbit LINE Pay box: Thai QR Bill Payment (tag 30) plus tag 39.
  @line_pay "00020101021139760016A90000000000000001032000203CsB0314210001251619720413RabbitLINEPay0503MRC30740016A00000067701011201150135554009220410220LPM200000024436108750307LINEPay530376454040.005802TH62140710SPMC0000006304571B"

  setup do
    previous = Application.get_env(:saneh_roi_ros, :promptpay)
    on_exit(fn -> Application.put_env(:saneh_roi_ros, :promptpay, previous) end)
  end

  defp put_target(target), do: Application.put_env(:saneh_roi_ros, :promptpay, target)

  defp amount(payload) do
    {:ok, qr} = Promptpay.parse(payload)
    Promptpay.fetch(qr, "54")
  end

  test "satang/1 converts whole baht" do
    assert Payments.satang(260) == 26_000
  end

  describe "with a PromptPay id" do
    test "a 260-baht bill charges 260.00 in tag 54" do
      put_target({:id, "080-123-4567"})

      payload = 260 |> Payments.satang() |> Payments.qr_payload()

      assert amount(payload) == {:ok, "260.00"}
      assert {:ok, qr} = Promptpay.parse(payload)
      assert Promptpay.fetch(qr, "01") == {:ok, "12"}
      assert Payments.configured?()
    end

    test "the data URI is the Thai QR Payment SVG of that payload" do
      put_target({:id, "0801234567"})

      assert "data:image/svg+xml;base64," <> svg = Payments.qr_data_uri(26_000)
      assert Base.decode64!(svg) == Promptpay.QR.svg(Payments.qr_payload(26_000))
    end

    test "no QR for nothing to pay" do
      put_target({:id, "0801234567"})

      assert Payments.qr_payload(0) == nil
      assert Payments.qr_data_uri(0) == nil
    end

    test "an id without digits is not usable" do
      put_target({:id, "abc"})

      refute Payments.configured?()
      assert Payments.qr_payload(100) == nil
      assert capture_log(fn -> Payments.warn_if_invalid() end) =~ "PROMPTPAY id:"
    end
  end

  describe "with a printed QR" do
    test "rewrites its amount and keeps the rest" do
      put_target({:qr, "  " <> @line_pay <> "\n"})

      payload = Payments.qr_payload(26_000)

      assert amount(payload) == {:ok, "260.00"}
      assert payload =~ "RabbitLINEPay"
      assert Payments.configured?()
    end

    test "a payload that does not parse disables the QR and warns" do
      put_target({:qr, "not a qr"})

      refute Payments.configured?()
      assert Payments.qr_data_uri(26_000) == nil
      assert capture_log(fn -> Payments.warn_if_invalid() end) =~ "PROMPTPAY qr:"
    end
  end

  test "nothing configured" do
    for target <- [nil, {:id, "  "}, :bogus] do
      put_target(target)

      assert Payments.target() == nil
      refute Payments.configured?()
      assert Payments.qr_data_uri(26_000) == nil
      assert capture_log(fn -> Payments.warn_if_invalid() end) == ""
    end
  end
end
