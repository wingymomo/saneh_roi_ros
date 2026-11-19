defmodule SanehRoiRos.Orders.Table do
  @moduledoc "A table in the shop."
  use Ecto.Schema

  schema "dining_tables" do
    field :number, :integer
  end
end
