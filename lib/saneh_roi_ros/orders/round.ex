defmodule SanehRoiRos.Orders.Round do
  @moduledoc "One send to the kitchen. Every round gets a new queue number."
  use Ecto.Schema

  alias SanehRoiRos.Orders.{Order, OrderItem}

  schema "order_rounds" do
    field :queue_date, :date
    field :queue_no, :integer
    field :sent_at, :utc_datetime

    belongs_to :order, Order
    has_many :items, OrderItem
  end
end
