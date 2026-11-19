defmodule SanehRoiRos.Orders.Order do
  @moduledoc "What one table has ordered. A table has at most one open order."
  use Ecto.Schema

  alias SanehRoiRos.Orders.{OrderItem, Round, Table}

  schema "orders" do
    field :status, :string, default: "open"

    belongs_to :table, Table
    has_many :rounds, Round
    has_many :items, OrderItem

    timestamps(type: :utc_datetime)
  end
end
