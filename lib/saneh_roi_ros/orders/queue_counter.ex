defmodule SanehRoiRos.Orders.QueueCounter do
  @moduledoc "The last queue number given out on a shop-local date."
  use Ecto.Schema

  @primary_key {:queue_date, :date, autogenerate: false}
  schema "queue_counters" do
    field :last_no, :integer
  end
end
