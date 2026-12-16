defmodule SanehRoiRos.Orders do
  @moduledoc """
  Taking orders at the tables.

  Lines are saved as they are added, so an unsent order survives a lost
  connection and shows on every device. Sending moves all unsent lines into a
  new round with the next queue number of the shop.

  `picks` is the staff's choice of options: `%{group_id => %{option_id => quantity}}`.
  """
  import Ecto.Query

  alias Phoenix.PubSub
  alias SanehRoiRos.Menu
  alias SanehRoiRos.Menu.{Item, Option, OptionGroup}
  alias SanehRoiRos.Orders.{Order, OrderItem, QueueCounter, Round, Table}
  alias SanehRoiRos.Repo

  @topic "orders"

  @doc "Subscribes the caller to `:orders_changed` messages."
  def subscribe, do: PubSub.subscribe(SanehRoiRos.PubSub, @topic)

  defp notify(result) do
    PubSub.broadcast(SanehRoiRos.PubSub, @topic, :orders_changed)
    result
  end

  # ---------------------------------------------------------------- tables

  @doc "Every table with the queue number of each round sent for its open order."
  def floor_plan do
    queues =
      from(r in Round,
        join: o in assoc(r, :order),
        where: o.status == "open",
        order_by: r.id,
        select: {o.table_id, r.queue_no}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for table <- Repo.all(from t in Table, order_by: t.number) do
      %{id: table.number, number: table.number, queues: Map.get(queues, table.id, [])}
    end
  end

  def get_table_by_number!(number), do: Repo.get_by!(Table, number: number)

  # ---------------------------------------------------------------- orders

  @doc "The table's open order with its rounds and lines, or `nil`."
  def get_open_order(%Table{id: table_id}) do
    Repo.one(
      from o in Order,
        where: o.table_id == ^table_id and o.status == "open",
        preload: [
          rounds: ^from(r in Round, order_by: r.id),
          items: ^from(i in OrderItem, order_by: i.id)
        ]
    )
  end

  @doc "Lines not sent to the kitchen yet."
  def draft_lines(nil), do: []
  def draft_lines(%Order{items: items}), do: Enum.filter(items, &is_nil(&1.round_id))

  @doc "Lines sent in `round`."
  def round_lines(%Order{items: items}, %Round{id: id}) do
    Enum.filter(items, &(&1.round_id == id))
  end

  @doc "Total of `lines`."
  def total(lines), do: lines |> Enum.map(&OrderItem.total/1) |> Enum.sum()

  @doc "Number of pieces in `lines`."
  def count(lines), do: lines |> Enum.map(& &1.quantity) |> Enum.sum()

  @doc "An unsent line of the table, or `nil`."
  def get_draft_line(%Table{id: table_id}, id) do
    Repo.one(
      from i in OrderItem,
        join: o in assoc(i, :order),
        where:
          i.id == ^id and is_nil(i.round_id) and o.table_id == ^table_id and o.status == "open"
    )
  end

  # ---------------------------------------------------------------- choosing options

  @doc """
  Whether a group is counted with a stepper instead of chips: a multi-choice
  group with a single priced option, such as ไข่ +10 per egg.
  """
  def counted_group?(%OptionGroup{multi: true, options: [option]}) do
    Option.price_label(option) != nil
  end

  def counted_group?(%OptionGroup{}), do: false

  @doc "The first required option group with nothing picked, or `nil`."
  def missing_group(%Item{} = item, picks) do
    item
    |> groups()
    |> Enum.find(&(&1.required and picked_options(&1, picks) == []))
  end

  @doc "Unit price of `item` in the size `variant_id` with `picks`."
  def unit_price(%Item{} = item, variant_id, picks) do
    Menu.unit_price(item, variant!(item, variant_id), chosen_options(item, picks))
  end

  defp groups(%Item{item_option_groups: links}), do: Enum.map(links, & &1.option_group)

  defp variant!(%Item{price_variants: variants}, id), do: Enum.find(variants, &(&1.id == id))

  defp picked_options(%OptionGroup{id: id, options: options}, picks) do
    picked = Map.get(picks, id, %{})

    for option <- options, quantity = Map.get(picked, option.id, 0), quantity > 0 do
      {option, quantity}
    end
  end

  defp chosen_options(item, picks) do
    Enum.flat_map(groups(item), &picked_options(&1, picks))
  end

  @doc """
  The saved fields of a line.

  Returns `{:error, :sold_out}` or `{:error, {:missing, group}}` when the line
  cannot be ordered.

  Options: `:note`, `:takeaway`, `:today`.
  """
  def build_line(%Item{} = item, variant_id, picks, opts \\ []) do
    today = Keyword.get_lazy(opts, :today, &Menu.today/0)

    cond do
      Menu.sold_out?(item, today) ->
        {:error, :sold_out}

      group = missing_group(item, picks) ->
        {:error, {:missing, group}}

      true ->
        variant = variant!(item, variant_id)

        {:ok,
         %{
           menu_item_id: item.id,
           price_variant_id: variant.id,
           item_name: item.name,
           variant_name: variant.name,
           unit_price: unit_price(item, variant_id, picks),
           selections: selections(item, picks),
           note: clean_note(opts[:note]),
           takeaway: Keyword.get(opts, :takeaway, false),
           print_to_kitchen: item.print_to_kitchen
         }}
    end
  end

  defp selections(item, picks) do
    for group <- groups(item), {option, quantity} <- picked_options(group, picks) do
      %{
        "group_id" => group.id,
        "group" => group.name,
        "option_id" => option.id,
        "name" => option.name,
        "quantity" => quantity
      }
    end
  end

  defp clean_note(nil), do: nil

  defp clean_note(note) do
    case String.trim(note) do
      "" -> nil
      note -> note
    end
  end

  @doc "`picks` of a saved line, for editing it."
  def line_picks(%OrderItem{selections: selections}) do
    Enum.reduce(selections, %{}, fn selection, picks ->
      %{"group_id" => group, "option_id" => option, "quantity" => quantity} = selection
      Map.update(picks, group, %{option => quantity}, &Map.put(&1, option, quantity))
    end)
  end

  # ---------------------------------------------------------------- changing lines

  @doc "Adds one piece to the table's order; the same choice again raises the quantity."
  def add_line(%Table{} = table, %Item{} = item, variant_id, picks, opts \\ []) do
    with {:ok, attrs} <- build_line(item, variant_id, picks, opts) do
      {:ok, line} = Repo.transaction(fn -> table |> lock_open_order() |> put_line(attrs) end)
      notify({:ok, line})
    end
  end

  defp lock_open_order(%Table{id: table_id}) do
    Repo.insert!(%Order{table_id: table_id},
      on_conflict: :nothing,
      conflict_target: {:unsafe_fragment, "(table_id) WHERE status = 'open'"}
    )

    Repo.one!(
      from o in Order, where: o.table_id == ^table_id and o.status == "open", lock: "FOR UPDATE"
    )
  end

  defp put_line(%Order{id: order_id}, attrs) do
    drafts = Repo.all(from i in OrderItem, where: i.order_id == ^order_id and is_nil(i.round_id))

    case Enum.find(drafts, &same_choice?(&1, attrs)) do
      nil ->
        Repo.insert!(struct!(%OrderItem{order_id: order_id}, attrs))

      line ->
        line |> Ecto.Changeset.change(quantity: line.quantity + 1) |> Repo.update!()
    end
  end

  defp same_choice?(line, attrs) do
    line.menu_item_id == attrs.menu_item_id and line.price_variant_id == attrs.price_variant_id and
      line.selections == attrs.selections and line.note == attrs.note and
      line.takeaway == attrs.takeaway
  end

  @doc """
  Replaces the choices of an unsent line, keeping its quantity.

  `line` may be stale: another device can send it to the kitchen or remove it
  while it is being edited. Then nothing is changed and this returns
  `{:error, :not_draft}`, so a line the kitchen already got is never rewritten.
  """
  def update_line(%OrderItem{id: id}, %Item{} = item, variant_id, picks, opts \\ []) do
    with {:ok, attrs} <- build_line(item, variant_id, picks, opts) do
      Repo.transaction(fn ->
        # Locking the row makes a concurrent send wait, or makes this see the send.
        case Repo.one(
               from i in OrderItem, where: i.id == ^id and is_nil(i.round_id), lock: "FOR UPDATE"
             ) do
          nil -> Repo.rollback(:not_draft)
          line -> line |> Ecto.Changeset.change(Map.to_list(attrs)) |> Repo.update!()
        end
      end)
      |> case do
        {:ok, _line} = result -> notify(result)
        error -> error
      end
    end
  end

  @doc "Raises or lowers the quantity of an unsent line. Reaching 0 removes the line."
  def change_quantity(%Table{} = table, line_id, delta) do
    case get_draft_line(table, line_id) do
      nil -> :ok
      %{quantity: quantity} = line when quantity + delta <= 0 -> Repo.delete!(line)
      line -> line |> Ecto.Changeset.change(quantity: line.quantity + delta) |> Repo.update!()
    end

    notify(:ok)
  end

  @doc "Switches ใส่ถุงกลับบ้าน on an unsent line."
  def set_takeaway(%Table{} = table, line_id, takeaway) do
    case get_draft_line(table, line_id) do
      nil -> :ok
      line -> line |> Ecto.Changeset.change(takeaway: takeaway) |> Repo.update!()
    end

    notify(:ok)
  end

  @doc """
  One tap on an item without options: `delta` is `1` or `-1` for the size `variant_id`.
  """
  def step_item(%Table{} = table, %Item{} = item, variant_id, 1) do
    add_line(table, item, variant_id, %{})
  end

  def step_item(%Table{} = table, %Item{} = item, variant_id, -1) do
    line =
      table
      |> get_open_order()
      |> draft_lines()
      |> Enum.find(&plain_line?(&1, item.id, variant_id))

    if line, do: change_quantity(table, line.id, -1), else: :ok
  end

  @doc "Whether `line` is the size `variant_id` of the item, with nothing added to it."
  def plain_line?(line, item_id, variant_id) do
    line.menu_item_id == item_id and line.price_variant_id == variant_id and
      line.selections == [] and is_nil(line.note) and not line.takeaway
  end

  # ---------------------------------------------------------------- kitchen

  @doc """
  Sends every unsent line to the kitchen as a new round with the next queue number.

  Returns `{:ok, round}`, or `{:ok, nil}` when nothing is waiting: pressing
  send twice, or retrying after a lost connection, never makes a second queue.
  """
  def send_to_kitchen(%Table{id: table_id}, today \\ Menu.today()) do
    {:ok, round} =
      Repo.transaction(fn ->
        order =
          Repo.one(
            from o in Order,
              where: o.table_id == ^table_id and o.status == "open",
              lock: "FOR UPDATE"
          )

        drafts =
          order && from(i in OrderItem, where: i.order_id == ^order.id and is_nil(i.round_id))

        if drafts && Repo.exists?(drafts) do
          round =
            Repo.insert!(%Round{
              order_id: order.id,
              queue_date: today,
              queue_no: next_queue_no(today),
              sent_at: DateTime.utc_now(:second)
            })

          Repo.update_all(drafts, set: [round_id: round.id])
          round
        end
      end)

    notify({:ok, round})
  end

  @doc """
  What the kitchen ticket of a sent round prints, or `nil` when the round is
  gone.

  A map of the table's number, the round's queue number and place among the
  order's rounds (1 for the first), the first round's queue number (which a
  round 2+ ticket points back to), when it was sent, and its lines.
  """
  def kitchen_ticket(round_id) do
    round =
      Repo.one(
        from r in Round,
          where: r.id == ^round_id,
          preload: [
            :items,
            order: [:table, rounds: ^from(r in Round, order_by: r.id)]
          ]
      )

    if round do
      rounds = round.order.rounds

      %{
        round_id: round.id,
        table_number: round.order.table.number,
        queue_no: round.queue_no,
        round_number: Enum.find_index(rounds, &(&1.id == round.id)) + 1,
        first_queue_no: hd(rounds).queue_no,
        sent_at: round.sent_at,
        lines: Enum.sort_by(round.items, & &1.id)
      }
    end
  end

  # ---------------------------------------------------------------- reporting

  @doc """
  How many orders were placed on `date`, the shop's day.

  An order is placed when its first round goes to the kitchen, and counts on
  that day only: later rounds, or paying after midnight, never count it again.
  Lines still waiting to be sent are not an order yet. Returns the count with
  how many of those orders are still `open` and how many are `paid`.
  """
  def count_placed(%Date{} = date \\ Menu.today()) do
    first_sent =
      from r in Round,
        group_by: r.order_id,
        having: min(r.queue_date) == ^date,
        select: %{order_id: r.order_id}

    counts =
      from(o in Order,
        join: f in subquery(first_sent),
        on: f.order_id == o.id,
        group_by: o.status,
        select: {o.status, count(o.id)}
      )
      |> Repo.all()
      |> Map.new()

    open = Map.get(counts, "open", 0)
    paid = Map.get(counts, "paid", 0)

    %{date: date, placed: open + paid, open: open, paid: paid}
  end

  # ---------------------------------------------------------------- paying

  @doc """
  Takes payment for the table's open order and closes it, freeing the table.

  `payment` is `%{method: :cash | :promptpay, total: total}` plus `received:`
  for cash. `total` is the bill the staff saw (and the customer scanned), in
  whole baht; it must still match the order, so a line changed on another
  device meanwhile is never charged at a stale amount.

  Lines not sent to the kitchen block paying: send them or remove them first,
  so nothing is billed that the kitchen never made and nothing made is left
  off the bill.

  Returns `{:ok, order}`, or `{:error, reason}` with `reason` one of:

    * `:no_order` — nothing is open, e.g. another device closed it already
    * `:nothing_sent` — no round has been sent to the kitchen
    * `:unsent_lines` — some lines are still waiting to be sent
    * `:total_changed` — the order no longer adds up to `total`
    * `:not_enough` — cash `received` is less than the total
  """
  def pay(%Table{id: table_id}, %{method: method, total: total} = payment)
      when method in [:cash, :promptpay] and is_integer(total) do
    received = if method == :cash, do: payment[:received]

    result =
      Repo.transaction(fn ->
        order =
          Repo.one(
            from o in Order,
              where: o.table_id == ^table_id and o.status == "open",
              lock: "FOR UPDATE"
          )

        with {:ok, order} <- payable(order, total, method, received) do
          order
          |> Ecto.Changeset.change(
            status: "paid",
            paid_at: DateTime.utc_now(:second),
            payment_method: method,
            paid_total: total,
            received: received
          )
          |> Repo.update!()
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, _order} -> notify(result)
      error -> error
    end
  end

  defp payable(nil, _total, _method, _received), do: {:error, :no_order}

  defp payable(order, total, method, received) do
    order = Repo.preload(order, [:rounds, :items], force: true)

    cond do
      order.rounds == [] ->
        {:error, :nothing_sent}

      draft_lines(order) != [] ->
        {:error, :unsent_lines}

      total(order.items) != total ->
        {:error, :total_changed}

      method == :cash and not (is_integer(received) and received >= total) ->
        {:error, :not_enough}

      true ->
        {:ok, order}
    end
  end

  defp next_queue_no(date) do
    counter =
      Repo.insert!(%QueueCounter{queue_date: date, last_no: 1},
        on_conflict: [inc: [last_no: 1]],
        conflict_target: :queue_date,
        returning: [:last_no]
      )

    counter.last_no
  end
end
