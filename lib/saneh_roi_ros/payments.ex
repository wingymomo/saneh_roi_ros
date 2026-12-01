defmodule SanehRoiRos.Payments do
  @moduledoc """
  Paying for a table with PromptPay.

  Where the money goes comes from the application environment, as one
  `{kind, value}` tuple:

      config :saneh_roi_ros, promptpay: {:id, "080-123-4567"}
      config :saneh_roi_ros, promptpay: {:qr, "000201010211..."}

  `{:id, id}` is a phone number, national/tax id, or eWallet id. `{:qr, payload}`
  is the payload text of a QR the shop already has — a LINE Pay box, for
  example. Scan the box with any QR reader app and paste the text; the app
  does not decode images. `config/runtime.exs` builds the tuple from
  `PROMPTPAY`, written `id:...` or `qr:...`.

  When there is no usable target, `configured?/0` returns `false` and the
  โอน / QR tab explains that PromptPay is not set up; cash still works. A QR
  that does not parse logs a warning at boot and does not stop the app.

  Amounts here are in satang (1 baht = 100 satang), as `Promptpay.put_amount/2`
  takes them. Order totals are whole baht; `satang/1` converts.
  """

  require Logger

  @doc "Whole `baht` in satang, the unit `qr_payload/1` takes."
  @spec satang(integer()) :: integer()
  def satang(baht) when is_integer(baht), do: baht * 100

  @doc """
  The shop's PromptPay target, or `nil` when none is configured.

  Surrounding whitespace is stripped from the value, so a newline copied in
  with a pasted QR does not fail the checksum. A blank value counts as none.
  """
  @spec target() :: {:id | :qr, String.t()} | nil
  def target do
    case Application.get_env(:saneh_roi_ros, :promptpay) do
      {kind, value} when kind in [:id, :qr] and is_binary(value) ->
        case String.trim(value) do
          "" -> nil
          trimmed -> {kind, trimmed}
        end

      _other ->
        nil
    end
  end

  @doc """
  Whether the shop can be paid by PromptPay.

  A `{:qr, payload}` that `Promptpay.parse/1` rejects, or an id without
  digits, counts as not configured.
  """
  @spec configured?() :: boolean()
  def configured?, do: match?({:ok, _promptpay}, promptpay())

  @doc """
  Logs a warning when PromptPay is set but unusable: a `qr:` payload that does
  not parse, or an `id:` without digits.

  Called once from `SanehRoiRos.Application.start/2`; startup continues and
  the transfer tab shows PromptPay as not set up.
  """
  @spec warn_if_invalid() :: :ok
  def warn_if_invalid do
    with {kind, _value} <- target(),
         {:error, reason} <- promptpay() do
      Logger.warning(
        "The PROMPTPAY #{kind}: value is not usable (#{inspect(reason)}); payment QR codes are disabled"
      )
    end

    :ok
  end

  @doc """
  The PromptPay payload charging `satang` to the shop.

  With a `{:qr, payload}` target, the payload is that code with its amount
  rewritten to `satang`. With `{:id, id}` it is built from the id.

  Returns `nil` when nothing usable is configured or the amount is not
  positive — a QR code for ฿0 would be a static one the customer has to fill
  in by hand, which is worse than showing nothing.
  """
  @spec qr_payload(integer()) :: String.t() | nil
  def qr_payload(satang) when is_integer(satang) do
    with true <- satang > 0,
         {:ok, qr} <- promptpay() do
      qr |> Promptpay.put_amount(satang) |> Promptpay.to_payload()
    else
      _ -> nil
    end
  end

  @doc """
  The Thai QR Payment code for `satang` as an SVG `data:` URI, ready for an
  `<img src>`. It carries the Thai QR Payment banner, the PromptPay logo and
  the Thai QR icon, and is a little taller than it is wide.

  Returns `nil` whenever `qr_payload/1` does.
  """
  @spec qr_data_uri(integer()) :: String.t() | nil
  def qr_data_uri(satang) when is_integer(satang) do
    if payload = qr_payload(satang) do
      "data:image/svg+xml;base64," <> Base.encode64(Promptpay.QR.svg(payload))
    end
  end

  defp promptpay do
    case target() do
      {:qr, qr} -> Promptpay.parse(qr)
      {:id, id} -> Promptpay.new(id)
      nil -> {:error, :not_configured}
    end
  end
end
