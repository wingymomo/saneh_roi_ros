defmodule SanehRoiRos.Orders.Order do
  @moduledoc """
  What one table has ordered. A table has at most one open order; paying
  marks it `"paid"`, which frees the table for the next one.

  `paid_total` and `received` are whole baht. `received` is the cash handed
  over, and `nil` for a PromptPay transfer.
  """
  use Ecto.Schema

  alias SanehRoiRos.Orders.{OrderItem, Round, Table}

  schema "orders" do
    field :status, :string, default: "open"
    field :paid_at, :utc_datetime
    field :payment_method, Ecto.Enum, values: [:cash, :promptpay]
    field :paid_total, :integer
    field :received, :integer

    belongs_to :table, Table
    has_many :rounds, Round
    has_many :items, OrderItem

    timestamps(type: :utc_datetime)
  end
end
