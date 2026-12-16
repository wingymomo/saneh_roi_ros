# Places an order through the UI of a running server, in a real browser, so
# the kitchen ticket comes out of the printer the way it does in the shop.
#
#     elixir scripts/place_order.exs [options]
#
# It treats the app as a black box: it knows nothing of the app's code or
# database, only what a person sees on the screen - menu names, sizes, option
# labels - so it runs against any server with the menu from
# priv/repo/seeds.exs (`mix ecto.setup`), like the one `mix phx.server`
# starts. The browser is driven with playwright_ex; on its first run the
# script downloads the Playwright driver and Chromium into
# ~/.cache/playwright_ex and ~/.cache/ms-playwright.
#
# It walks one table through the ordering screens at phone size:
#
#   round 1 - the order on the 0i-5 kitchen ticket mockup:
#             น้ำตก พิเศษ (เส้นเล็ก · หมูตุ๋น · ไม่ใส่ผัก) with a note,
#             ชาไทย แก้ว ×2, น้ำตก ธรรมดา (เส้นใหญ่ · หมูสับ) in a bag,
#             ข้าวมันไก่ พิเศษ (ไก่ผสม) in a bag, and ขนมถุง, which the kitchen
#             ticket leaves for the counter
#   round 2 - ลูกชิ้นลวก 30 and ข้าวสวย, a "สั่งเพิ่ม" ticket (with --rounds 2)
#
# Whether the ticket printed is read off the screen, as staff would see it.
#
# Options:
#
#   --url URL    the server (default: http://localhost:4000)
#   --table N    the table to order for (default: the first free one)
#   --rounds N   1 or 2 (default: 1)
#   --show       show the browser window instead of running headless

# Pinned: bump the ref to pick up a newer playwright_ex.
Mix.install([
  {:playwright_ex,
   github: "wingyplus/playwright_ex", ref: "a9a104e2dc0a73e3ef90fce60cf8f22be152be84"}
])

defmodule PlaceOrder.UI do
  @moduledoc false
  # The page, the way a person uses it: by what is written on the screen.

  alias Playwright.{Locator, Page}

  @timeout 10_000

  def step(message), do: IO.puts("  · #{message}")

  # Clicks sent before the LiveView socket connects are dropped.
  def await_live(page, root_id) do
    page |> Page.locator(".phx-connected ##{root_id}") |> wait(:attached)
  end

  def wait(locator, state \\ :visible, timeout \\ @timeout),
    do: Locator.wait_for!(locator, state: state, timeout: timeout)

  def click(locator), do: Locator.click!(locator, timeout: @timeout)

  def text(locator), do: locator |> Locator.inner_text!() |> String.split() |> Enum.join(" ")

  def tab(page, category) do
    page
    |> Page.locator("#order-tabs")
    |> Locator.get_by_role(:button, name: category, exact: true)
    |> click()
  end

  @doc """
  Opens a dish's options sheet and adds one with the given size and options
  (`{group, option}` as written on the sheet), note and takeaway switch.
  """
  def add_with_options(page, category, name, size, picks, opts \\ []) do
    step("#{name} #{size} · #{Enum.map_join(picks, " · ", &elem(&1, 1))}")
    tab(page, category)

    # The tile shows the dish's name, with its short name under it.
    page
    |> Page.locator("#order-entries a")
    |> Locator.filter(has: Page.get_by_text(page, name, exact: true))
    |> click()

    sheet = Page.locator(page, "#order-item")
    wait(sheet)

    # A size button holds its name and its price ("พิเศษ" "60").
    sheet |> Locator.locator("#section-size button") |> Locator.filter(has_text: size) |> click()

    for {group, option} <- picks do
      sheet
      |> Locator.locator("section")
      |> Locator.filter(has: Page.get_by_role(page, :heading, name: group, exact: true))
      |> Locator.get_by_role(:button, name: option, exact: true)
      |> click()
    end

    if note = opts[:note], do: sheet |> Locator.locator("#line_note") |> Locator.fill!(note)

    if opts[:takeaway] do
      switch = Page.get_by_role(page, :switch, name: "ใส่ถุงกลับบ้าน")
      click(switch)
      page |> Page.get_by_role(:switch, name: "ใส่ถุงกลับบ้าน", checked: true) |> wait()
    end

    page |> Page.locator("#add-line:not([disabled])") |> click()
    wait(sheet, :hidden)
  end

  @doc """
  Adds `count` with the −/+ stepper labelled `label`: "ชาไทย แก้ว" for a
  drink, "ขนมถุง 30 บาท" for a snack, "ข้าวสวย" for an extra.
  """
  def add_with_stepper(page, category, label, count) do
    step("#{label} ×#{count}")
    tab(page, category)
    stepper = Page.get_by_role(page, :group, name: label, exact: true)

    for n <- 1..count do
      stepper |> Locator.locator(~s|button[aria-label^="เพิ่ม"]|) |> click()
      stepper |> Locator.locator(~s|[id$="-value"]|) |> Locator.filter(has_text: "#{n}") |> wait()
    end
  end

  @doc "Adds one with the price button labelled `label`, e.g. \"ลูกชิ้นลวก 30 บาท\"."
  def add_with_price(page, category, label) do
    step(label)
    tab(page, category)
    page |> Page.get_by_role(:button, name: label, exact: true) |> click()
    page |> Page.locator("#order-bar") |> wait()
  end

  @doc """
  Sends from the summary and reads the outcome off the table plan: the queue
  number, and whether the failure alert came up instead of the ticket.
  """
  def send_to_kitchen(page) do
    page |> Page.locator("#order-bar-cta") |> click()
    await_live(page, "order-summary")
    page |> Page.locator("#send-to-kitchen") |> click()
    await_live(page, "order-tables")

    banner = Page.locator(page, "#sent-banner")
    wait(banner)
    queue = queue(text(banner))

    # The ticket prints after the table plan comes up; a failure raises an
    # alert over it.
    alert = Page.locator(page, "#print-failed")

    case Locator.wait_for(alert, state: :visible, timeout: 8_000) do
      :ok -> IO.puts("  ✗ queue ##{queue} sent, but the ticket did not print: #{text(alert)}")
      {:error, _timeout} -> IO.puts("  ✓ queue ##{queue} sent")
    end

    queue
  end

  defp queue(text) do
    case Regex.run(~r/#(\d+)/, text) do
      [_, queue] -> queue
      nil -> "?"
    end
  end
end

defmodule PlaceOrder do
  @moduledoc false

  alias PlaceOrder.UI
  alias Playwright.{Browser, BrowserContext, Driver, Locator, Page}

  def main(argv) do
    {opts, _args} =
      OptionParser.parse!(argv,
        strict: [url: :string, table: :integer, rounds: :integer, show: :boolean]
      )

    url = opts |> Keyword.get(:url, "http://localhost:4000") |> String.trim_trailing("/")

    install!()
    {:ok, pw} = Playwright.start_link()

    page =
      pw
      |> Playwright.launch!(headless: not Keyword.get(opts, :show, false))
      |> Browser.new_context!(
        viewport: %Playwright.ViewportSize{width: 390, height: 844},
        is_mobile: true,
        has_touch: true
      )
      |> BrowserContext.new_page!()

    try do
      run(page, url, opts)
    rescue
      error ->
        shot = Path.expand("place_order_failure.png")
        Page.screenshot(page, path: shot)
        log = with %Playwright.Error{log: log} <- error, do: Enum.take(log, -6), else: (_ -> [])
        log = Enum.map_join(log, "", &"\n    #{&1}")
        IO.puts(:stderr, "Stopped: #{Exception.message(error)}#{log}\nThe screen then: #{shot}")
        System.halt(1)
    after
      Playwright.stop(pw)
    end
  end

  defp run(page, url, opts) do
    case Page.goto(page, url <> "/") do
      {:ok, _response} ->
        :ok

      {:error, error} ->
        raise "#{url} is not answering (#{Exception.message(error)}): start the server"
    end

    UI.await_live(page, "order-tables")

    table =
      Keyword.get_lazy(opts, :table, fn ->
        # A free table opens the menu; a busy one, its summary.
        page
        |> Page.locator(~s|#tables a[href$="/menu"]|)
        |> Locator.first()
        |> Locator.get_attribute!("id")
        |> String.replace_prefix("tables-", "")
      end)

    table_tile = Page.locator(page, "#tables-#{table}")

    IO.puts("Table #{table}, round 1:")
    UI.click(table_tile)
    UI.await_live(page, "order-menu")

    UI.add_with_options(
      page,
      "ก๋วยเตี๋ยว",
      "น้ำตก",
      "พิเศษ",
      [{"เส้น", "เส้นเล็ก"}, {"เนื้อสัตว์", "หมูตุ๋น"}, {"ไม่ใส่", "ไม่ใส่ผัก"}],
      note: "ขอผักดองเยอะ"
    )

    UI.add_with_stepper(page, "เครื่องดื่ม", "ชาไทย แก้ว", 2)

    UI.add_with_options(
      page,
      "ก๋วยเตี๋ยว",
      "น้ำตก",
      "ธรรมดา",
      [{"เส้น", "เส้นใหญ่"}, {"เนื้อสัตว์", "หมูสับ"}],
      takeaway: true
    )

    UI.add_with_options(page, "ข้าว", "ข้าวมันไก่", "พิเศษ", [{"ไก่", "ไก่ผสม"}], takeaway: true)
    UI.add_with_stepper(page, "ขนมถุง", "ขนมถุง 30 บาท", 1)

    queues = [UI.send_to_kitchen(page)]

    queues =
      if Keyword.get(opts, :rounds, 1) >= 2 do
        IO.puts("Table #{table}, round 2:")
        UI.click(table_tile)
        UI.await_live(page, "order-summary")
        page |> Page.locator("#order-more") |> UI.click()
        UI.await_live(page, "order-menu")

        UI.add_with_price(page, "เพิ่มเติม", "ลูกชิ้นลวก 30 บาท")
        UI.add_with_stepper(page, "เพิ่มเติม", "ข้าวสวย", 1)

        queues ++ [UI.send_to_kitchen(page)]
      else
        queues
      end

    IO.puts("Done: table #{table}, queue #{Enum.map_join(queues, " ", &"##{&1}")}.")
  end

  # The driver (Node.js and playwright-core) and Chromium, downloaded once
  # and kept outside the checkout.
  defp install! do
    cache = Path.join(System.user_home!(), ".cache/playwright_ex")

    Application.put_env(
      :playwright_ex,
      :install_dir,
      Path.join(cache, "playwright-#{Driver.version()}")
    )

    unless Driver.installed?() do
      IO.puts("Installing the Playwright driver #{Driver.version()}…")

      case Driver.install() do
        {:ok, _dir} -> :ok
        {:ok, _dir, :no_node} -> :ok
        {:error, reason} -> raise "could not install the Playwright driver: #{inspect(reason)}"
      end
    end

    {:ok, cli} = Driver.cli_path([])
    {:ok, node} = Driver.node_path([])

    # Quick when Chromium is already there.
    case System.cmd(node, [cli, "install", "chromium"], stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {output, _status} -> raise "could not install Chromium:\n#{output}"
    end
  end
end

PlaceOrder.main(System.argv())
