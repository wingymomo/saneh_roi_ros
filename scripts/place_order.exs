# Places an order through the real UI, in Chrome, so the kitchen ticket comes
# out of the printer the way it does in the shop.
#
#     mix run --no-start scripts/place_order.exs [options]
#
# It sets up the dev database (create, migrate, and seed the menu when it is
# empty), starts the app with its web server, opens Chrome at phone size, and
# walks one table through the ordering screens:
#
#   round 1 - the order on the 0i-5 kitchen ticket mockup:
#             น้ำตก พิเศษ (เส้นเล็ก · หมูตุ๋น · ไม่ใส่ผัก) with a note,
#             ชาไทย แก้ว ×2, น้ำตก ธรรมดา (เส้นใหญ่ · หมูสับ) in a bag,
#             ข้าวมันไก่ พิเศษ (ไก่ผสม) in a bag, and ขนมถุง, which the kitchen
#             ticket leaves for the counter
#   round 2 - ลูกชิ้นลวก 30 and ข้าวสวย, a "สั่งเพิ่ม" ticket (with --rounds 2)
#
# The printer is whatever PRINTER_* says (mise.local.toml on a dev machine);
# with none, the order still goes through and only the queue number shows.
# The app is started here, so stop `mix phx.server` first: two apps cannot
# both hold the port, or a USB printer.
#
# Options:
#
#   --table N    the table to order for (default: the first free one)
#   --rounds N   1 or 2 (default: 1)
#   --show       show the browser window instead of running headless
#   --port N     the port to serve on (default: PORT, or 4000)
#
# Needs Chrome and a matching chromedriver (`mise install`, see mise.toml, or
# CHROMEDRIVER_PATH).

{opts, _args} =
  OptionParser.parse!(System.argv(),
    strict: [table: :integer, rounds: :integer, show: :boolean, port: :integer]
  )

# Dev logs every query; the steps below are what is worth reading.
Logger.configure(level: :info)

rounds = Keyword.get(opts, :rounds, 1)
port = Keyword.get_lazy(opts, :port, fn -> String.to_integer(System.get_env("PORT", "4000")) end)

# ------------------------------------------------------------------ the app

Mix.Task.run("ecto.create", ["--quiet"])
Mix.Task.run("ecto.migrate", ["--quiet"])

endpoint = Application.get_env(:saneh_roi_ros, SanehRoiRosWeb.Endpoint)

Application.put_env(
  :saneh_roi_ros,
  SanehRoiRosWeb.Endpoint,
  endpoint
  |> Keyword.put(:server, true)
  |> Keyword.put(:http, Keyword.put(endpoint[:http] || [], :port, port))
  # No asset watchers: the script only needs the assets as they are built.
  |> Keyword.put(:watchers, [])
)

{:ok, _apps} = Application.ensure_all_started(:saneh_roi_ros)

alias SanehRoiRos.Menu
alias SanehRoiRos.Orders
alias SanehRoiRos.Printing
alias SanehRoiRos.Repo

if Repo.aggregate(Menu.Item, :count) == 0, do: Code.eval_file("priv/repo/seeds.exs")

IO.puts(
  if Printing.available?(),
    do: "Printing to #{inspect(Printing.transport())}.",
    else: "No printer set up (PRINTER_*): the order goes through without a ticket."
)

# ------------------------------------------------------------------ the browser

Application.put_env(:wallaby, :driver, Wallaby.Chrome)
Application.put_env(:wallaby, :base_url, "http://localhost:#{port}")
Application.put_env(:wallaby, :screenshot_on_failure, false)

Application.put_env(:wallaby, :chromedriver,
  headless: not Keyword.get(opts, :show, false),
  path: System.get_env("CHROMEDRIVER_PATH", "chromedriver")
)

case Application.ensure_all_started(:wallaby) do
  {:ok, _apps} ->
    :ok

  {:error, reason} ->
    Mix.raise("""
    Wallaby could not start: #{inspect(reason)}
    It needs Chrome and a chromedriver of the same major version (`mise install`,
    see mise.toml, or CHROMEDRIVER_PATH).
    """)
end

defmodule PlaceOrder do
  @moduledoc false

  import Wallaby.Browser
  import Wallaby.Query, only: [css: 1, css: 2]

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Repo

  @phone {390, 844}

  def start_session do
    {:ok, session} = Wallaby.start_session()
    {width, height} = @phone

    # headless Chrome keeps its window at least 500px wide, so the phone size
    # comes from device emulation instead.
    {:ok, _} =
      Wallaby.HTTPClient.request(:post, "#{session.session_url}/goog/cdp/execute", %{
        cmd: "Emulation.setDeviceMetricsOverride",
        params: %{width: width, height: height, deviceScaleFactor: 1, mobile: true}
      })

    session
  end

  def step(message), do: IO.puts("  · #{message}")

  # Clicks sent before the LiveView socket connects are dropped.
  def await_live(session, root_id), do: assert_has(session, css(".phx-connected ##{root_id}"))

  def visit_live(session, path, root_id), do: session |> visit(path) |> await_live(root_id)

  # Scrolls the target to the middle first: a plain click can land on the
  # sticky category tabs.
  def click_centered(session, selector) do
    execute_script(
      session,
      ~s|document.querySelector(arguments[0]).scrollIntoView({block: "center"})|,
      [selector]
    )

    click(session, css(selector))
  end

  def item(name) do
    Menu.Item
    |> Repo.get_by!(name: name)
    |> Repo.preload([:price_variants, option_groups: :options])
  end

  def variant(item, name) do
    Enum.find(item.price_variants, &(&1.name == name)) ||
      raise "#{item.name} has no size #{name}"
  end

  def tab(session, category) do
    categories = Menu.list_categories()
    index = Enum.find_index(categories, &(&1.name == category)) || raise "no category #{category}"
    click_centered(session, "#order-tabs-#{index}")
  end

  @doc """
  Opens `item`'s options sheet and adds one with the given size and options
  (`{group, option}` names), note and takeaway switch.
  """
  def add_with_options(session, category, item, size, picks, opts \\ []) do
    step("#{item.name} #{size} · #{Enum.map_join(picks, " · ", &elem(&1, 1))}")
    tab(session, category)
    click_centered(session, "#entries-#{item.id}")
    assert_has(session, css("#order-item"))

    click_centered(session, "#size-#{variant(item, size).id}")

    for {group_name, option_name} <- picks do
      group =
        Enum.find(item.option_groups, &(&1.name == group_name)) ||
          raise "#{item.name} has no option group #{group_name}"

      option =
        Enum.find(group.options, &(&1.name == option_name)) ||
          raise "#{group_name} has no option #{option_name}"

      click_centered(session, "#option-#{group.id}-#{option.id}")
    end

    if note = opts[:note], do: fill_in(session, css("#line_note"), with: note)

    if opts[:takeaway] do
      click_centered(session, "#line-takeaway")
      assert_has(session, css("#line-takeaway[aria-checked='true']"))
    end

    click_centered(session, "#add-line")
    assert_has(session, css("#order-menu"))
  end

  @doc "Adds `count` of a drink or snack size with its row's stepper."
  def add_with_stepper(session, category, item, size, count, stepper_suffix \\ "") do
    step("#{item.name} #{size} ×#{count}")
    tab(session, category)
    stepper = "#entries-#{item.id}-#{variant(item, size).id}#{stepper_suffix}"

    for n <- 1..count do
      click_centered(session, "#{stepper}-plus")
      assert_has(session, css("#{stepper}-value", text: "#{n}"))
    end
  end

  @doc "Adds one with a price button, as on the เพิ่มเติม tab."
  def add_with_price(session, category, item, size) do
    step("#{item.name} #{size}")
    tab(session, category)
    click_centered(session, "#entries-#{item.id}-#{variant(item, size).id}")
    assert_has(session, css("#order-bar"))
  end

  @doc """
  Sends from the summary, then waits on the table plan for the ticket: the
  failure banner, or a quiet few seconds when it printed.
  """
  def send_to_kitchen(session, table) do
    click_centered(session, "#order-bar-cta")
    await_live(session, "order-summary")
    click_centered(session, "#send-to-kitchen")
    await_live(session, "order-tables")
    assert_has(session, css("#tables-#{table}[data-busy]"))

    if wait_for(session, "#print-failed", 10_000) do
      message = session |> find(css("#print-failed")) |> Wallaby.Element.text()
      IO.puts("  ✗ the ticket did not print:\n    #{String.replace(message, "\n", "\n    ")}")
    else
      IO.puts("  ✓ sent")
    end
  end

  defp wait_for(session, selector, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn ->
      cond do
        has?(session, css(selector)) -> :found
        System.monotonic_time(:millisecond) > deadline -> :timeout
        true -> Process.sleep(200)
      end
    end)
    |> Enum.find(&(&1 in [:found, :timeout]))
    |> Kernel.==(:found)
  end
end

import PlaceOrder

table =
  Keyword.get_lazy(opts, :table, fn ->
    case Enum.find(Orders.floor_plan(), &(&1.queues == [])) do
      nil -> Mix.raise("Every table is busy: pass --table N, or pay one off first.")
      free -> free.number
    end
  end)

session = start_session()

try do
  IO.puts("Table #{table}, round 1:")
  session = visit_live(session, "/", "order-tables")
  click_centered(session, "#tables-#{table}")
  await_live(session, "order-menu")

  nam_tok = item("น้ำตก")

  add_with_options(
    session,
    "ก๋วยเตี๋ยว",
    nam_tok,
    "พิเศษ",
    [{"เส้น", "เส้นเล็ก"}, {"เนื้อสัตว์", "หมูตุ๋น"}, {"ไม่ใส่", "ไม่ใส่ผัก"}],
    note: "ขอผักดองเยอะ"
  )

  add_with_stepper(session, "เครื่องดื่ม", item("ชาไทย"), "แก้ว", 2)

  add_with_options(
    session,
    "ก๋วยเตี๋ยว",
    nam_tok,
    "ธรรมดา",
    [{"เส้น", "เส้นใหญ่"}, {"เนื้อสัตว์", "หมูสับ"}],
    takeaway: true
  )

  add_with_options(session, "ข้าว", item("ข้าวมันไก่"), "พิเศษ", [{"ไก่", "ไก่ผสม"}], takeaway: true)
  add_with_stepper(session, "ขนมถุง", item("ขนมถุง"), "ถุงเล็ก", 1, "-qty")

  send_to_kitchen(session, table)

  if rounds >= 2 do
    IO.puts("Table #{table}, round 2:")
    click_centered(session, "#tables-#{table}")
    await_live(session, "order-summary")
    click_centered(session, "#order-more")
    await_live(session, "order-menu")

    add_with_price(session, "เพิ่มเติม", item("ลูกชิ้นลวก"), "30")
    add_with_price(session, "เพิ่มเติม", item("ข้าวสวย"), "ธรรมดา")

    send_to_kitchen(session, table)
  end

  %{rounds: sent} = Orders.get_open_order(Orders.get_table_by_number!(table))
  IO.puts("Done: table #{table}, queue #{Enum.map_join(sent, " ", &"##{&1.queue_no}")}.")
after
  Wallaby.end_session(session)
end
