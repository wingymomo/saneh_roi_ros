defmodule SanehRoiRos.Orders.OrderItem do
  @moduledoc """
  One line of an order. `round_id` is `nil` until it is sent to the kitchen.

  `selections` holds the chosen options as maps with the string keys
  `"group_id"`, `"group"`, `"option_id"`, `"name"` and `"quantity"`.
  """
  use Ecto.Schema

  alias SanehRoiRos.Orders.{Order, Round}

  schema "order_items" do
    field :menu_item_id, :integer
    field :price_variant_id, :integer
    field :item_name, :string
    field :variant_name, :string
    field :unit_price, :integer
    field :quantity, :integer, default: 1
    field :selections, {:array, :map}, default: []
    field :note, :string
    field :takeaway, :boolean, default: false
    field :print_to_kitchen, :boolean, default: true

    belongs_to :order, Order
    belongs_to :round, Round

    timestamps(type: :utc_datetime)
  end

  @doc "Price of the whole line."
  def total(%__MODULE__{unit_price: price, quantity: quantity}), do: price * quantity

  @doc """
  The size and chosen options as one line of text.

      iex> SanehRoiRos.Orders.OrderItem.details(%SanehRoiRos.Orders.OrderItem{
      ...>   variant_name: "พิเศษ",
      ...>   selections: [
      ...>     %{"name" => "เส้นเล็ก", "quantity" => 1},
      ...>     %{"name" => "ไข่", "quantity" => 3}
      ...>   ]
      ...> })
      "พิเศษ · เส้นเล็ก · ไข่ ×3"
  """
  def details(%__MODULE__{variant_name: variant} = line) do
    Enum.join([variant | options(line)], " · ")
  end

  @doc """
  The chosen options alone, without the size: the kitchen ticket prints the
  size beside the dish's name.

      iex> SanehRoiRos.Orders.OrderItem.options_text(%SanehRoiRos.Orders.OrderItem{
      ...>   variant_name: "พิเศษ",
      ...>   selections: [
      ...>     %{"name" => "เส้นเล็ก", "quantity" => 1},
      ...>     %{"name" => "ไข่", "quantity" => 3}
      ...>   ]
      ...> })
      "เส้นเล็ก · ไข่ ×3"
  """
  def options_text(%__MODULE__{} = line), do: line |> options() |> Enum.join(" · ")

  defp options(%__MODULE__{selections: selections}) do
    Enum.map(selections, fn
      %{"name" => name, "quantity" => 1} -> name
      %{"name" => name, "quantity" => quantity} -> "#{name} ×#{quantity}"
    end)
  end
end
