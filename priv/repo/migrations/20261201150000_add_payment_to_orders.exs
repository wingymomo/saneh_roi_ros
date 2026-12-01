defmodule SanehRoiRos.Repo.Migrations.AddPaymentToOrders do
  use Ecto.Migration

  # Paying closes the order: its status becomes "paid", which frees the table
  # (only an "open" order holds one). The bill is kept as it was charged, in
  # whole baht, so later edits to lines can never change a paid total.
  def change do
    alter table(:orders) do
      add :paid_at, :utc_datetime
      add :payment_method, :string
      add :paid_total, :integer
      # Cash handed over, for the change given back; nil for a transfer.
      add :received, :integer
    end

    create constraint(:orders, :status_known, check: "status IN ('open', 'paid')")

    create constraint(:orders, :paid_has_payment,
             check: """
             status <> 'paid' OR (paid_at IS NOT NULL AND paid_total >= 0 AND
               payment_method IN ('cash', 'promptpay'))
             """
           )

    create constraint(:orders, :cash_covers_total,
             check: "payment_method <> 'cash' OR received >= paid_total"
           )
  end
end
