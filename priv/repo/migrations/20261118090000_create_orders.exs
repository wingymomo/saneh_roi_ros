defmodule SanehRoiRos.Repo.Migrations.CreateOrders do
  use Ecto.Migration

  def change do
    create table(:dining_tables) do
      add :number, :integer, null: false
    end

    create unique_index(:dining_tables, [:number])

    # The shop has 15 tables (HANDOFF §1).
    execute(
      "INSERT INTO dining_tables (number) SELECT generate_series(1, 15)",
      "DELETE FROM dining_tables"
    )

    # Queue numbers run across the whole shop and start again every day.
    create table(:queue_counters, primary_key: false) do
      add :queue_date, :date, primary_key: true
      add :last_no, :integer, null: false
    end

    create table(:orders) do
      add :table_id, references(:dining_tables, on_delete: :restrict), null: false
      add :status, :string, null: false, default: "open"

      timestamps(type: :utc_datetime)
    end

    create unique_index(:orders, [:table_id],
             where: "status = 'open'",
             name: :orders_one_open_per_table
           )

    create table(:order_rounds) do
      add :order_id, references(:orders, on_delete: :delete_all), null: false
      add :queue_date, :date, null: false
      add :queue_no, :integer, null: false
      add :sent_at, :utc_datetime, null: false
    end

    create index(:order_rounds, [:order_id])
    create unique_index(:order_rounds, [:queue_date, :queue_no])

    # Names and prices are copied onto the line, so later menu edits never
    # change an order. `round_id` is empty until the line is sent to the kitchen.
    create table(:order_items) do
      add :order_id, references(:orders, on_delete: :delete_all), null: false
      add :round_id, references(:order_rounds, on_delete: :restrict)
      add :menu_item_id, references(:menu_items, on_delete: :nilify_all)
      add :price_variant_id, references(:price_variants, on_delete: :nilify_all)
      add :item_name, :string, null: false
      add :variant_name, :string, null: false
      add :unit_price, :integer, null: false
      add :quantity, :integer, null: false, default: 1
      add :selections, {:array, :map}, null: false, default: []
      add :note, :string
      add :takeaway, :boolean, null: false, default: false
      add :print_to_kitchen, :boolean, null: false, default: true

      timestamps(type: :utc_datetime)
    end

    create index(:order_items, [:order_id])
    create index(:order_items, [:round_id])
    create constraint(:order_items, :quantity_positive, check: "quantity > 0")
  end
end
