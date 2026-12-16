defmodule SanehRoiRosWeb.MCP.CountOrders do
  @moduledoc """
  How many orders were placed on a day (today by default, in the shop's time
  zone). An order counts once, on the day its first round was sent to the
  kitchen; lines not sent yet are not counted. Also returns how many of those
  orders are still open and how many are paid.
  """
  use Anubis.Server.Component,
    type: :tool,
    name: "count_orders",
    title: "Count placed orders",
    annotations: %{"readOnlyHint" => true, "idempotentHint" => true}

  alias Anubis.Server.Response
  alias SanehRoiRos.Orders

  schema do
    field :date, :string, description: "The shop's day as YYYY-MM-DD. Leave out for today."
  end

  output_schema do
    field :date, :string, required: true
    field :placed, :integer, required: true
    field :open, :integer, required: true
    field :paid, :integer, required: true
  end

  @impl true
  def execute(params, frame) do
    case day(params[:date] || params["date"]) do
      {:ok, date} ->
        counts = Orders.count_placed(date)

        {:reply, Response.structured(Response.tool(), %{counts | date: Date.to_iso8601(date)}),
         frame}

      :error ->
        {:reply, Response.error(Response.tool(), "date must be YYYY-MM-DD"), frame}
    end
  end

  defp day(nil), do: {:ok, SanehRoiRos.Menu.today()}

  defp day(text) do
    case Date.from_iso8601(text) do
      {:ok, date} -> {:ok, date}
      {:error, _} -> :error
    end
  end
end
