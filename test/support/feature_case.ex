defmodule SanehRoiRosWeb.FeatureCase do
  @moduledoc """
  Case for browser tests driven by Wallaby (Chrome + chromedriver).

  Tests using it are tagged `:feature`; they are skipped automatically when
  chromedriver is not available (see `test/test_helper.exs`).
  """
  use ExUnit.CaseTemplate

  import Wallaby.Browser

  using do
    quote do
      use Wallaby.Feature

      import Wallaby.Query
      import SanehRoiRosWeb.FeatureCase

      @moduletag :feature
    end
  end

  @phone {390, 844}
  @desktop {1440, 900}

  @doc "Phone viewport (width, height) — the base layout."
  def phone, do: @phone

  @doc "Desktop viewport (width, height)."
  def desktop, do: @desktop

  @doc """
  Sets the page viewport to exactly `{width, height}` CSS pixels.

  `resize_window/3` cannot do this for phones: headless Chrome keeps the
  window at least 500px wide. This uses Chrome's device emulation instead
  (through chromedriver's CDP endpoint); it lasts for the session, across
  navigations. Widths below 768px are emulated as a mobile device.
  """
  def set_viewport(session, {width, height}) do
    {:ok, _} =
      Wallaby.HTTPClient.request(:post, "#{session.session_url}/goog/cdp/execute", %{
        cmd: "Emulation.setDeviceMetricsOverride",
        params: %{width: width, height: height, deviceScaleFactor: 1, mobile: width < 768}
      })

    session
  end

  @doc """
  Visits `path` and waits until the LiveView rendering `#root_id` is connected.

  Clicks sent before the socket connects are dropped, so every journey step
  that lands on a new LiveView should wait for this.
  """
  def visit_live(session, path, root_id) do
    session
    |> Wallaby.Browser.visit(path)
    |> await_live(root_id)
  end

  @doc "Waits for the connected LiveView whose root contains `#root_id`."
  def await_live(session, root_id) do
    Wallaby.Browser.assert_has(session, Wallaby.Query.css(".phx-connected ##{root_id}"))
  end

  @doc """
  Signs the browser in with `role` ("staff", "manager" or "owner").

  There is no login yet (see `SanehRoiRosWeb.StaffAccess`): the role is the
  `"staff_role"` session key, so this writes a signed session cookie. The
  browser must be on the app's origin to receive the cookie, so it first
  opens the home page.
  """
  def sign_in_as(session, role) when role in ~w(staff manager owner) do
    session
    |> Wallaby.Browser.visit("/")
    |> Wallaby.Browser.set_cookie(session_cookie_key(), session_cookie(%{"staff_role" => role}))
  end

  defp session_cookie_key, do: Keyword.fetch!(SanehRoiRosWeb.Endpoint.session_options(), :key)

  defp session_cookie(data) do
    opts = Plug.Session.init(SanehRoiRosWeb.Endpoint.session_options())

    conn =
      Plug.Test.conn(:get, "/")
      |> Map.put(:secret_key_base, SanehRoiRosWeb.Endpoint.config(:secret_key_base))
      |> Plug.Session.call(opts)
      |> Plug.Conn.fetch_session()

    conn =
      data
      |> Enum.reduce(conn, fn {k, v}, conn -> Plug.Conn.put_session(conn, k, v) end)
      |> Plug.Conn.send_resp(200, "")

    conn.resp_cookies[session_cookie_key()].value
  end

  @doc """
  Layout facts of the page: viewport width, document scroll width, and the
  bounding rect of each selector (`nil` when absent).
  """
  def layout(session, selectors \\ []) do
    eval_js(
      session,
      """
      const rect = (sel) => {
        const el = document.querySelector(sel);
        if (!el) return null;
        const r = el.getBoundingClientRect();
        return {left: r.left, right: r.right, top: r.top, bottom: r.bottom, width: r.width, height: r.height};
      };
      return {
        viewport: window.innerWidth,
        scroll_width: document.documentElement.scrollWidth,
        rects: Object.fromEntries(arguments[0].map((s) => [s, rect(s)]))
      };
      """,
      [selectors]
    )
  end

  @doc "Number of grid columns of the first element matching `selector`."
  def grid_columns(session, selector) do
    session
    |> computed_style(selector, "grid-template-columns")
    |> String.split(" ", trim: true)
    |> length()
  end

  @doc "Runs `script` in the browser and returns its result."
  def eval_js(session, script, args \\ []) do
    ref = make_ref()
    Wallaby.Browser.execute_script(session, script, args, &send(self(), {ref, &1}))

    receive do
      {^ref, value} -> value
    after
      5_000 -> flunk("script did not return: #{script}")
    end
  end

  @doc """
  Scrolls `selector` to the middle of the viewport, then clicks it.

  Plain `click/2` may scroll the target just under the sticky category tabs,
  so the click lands on the tabs instead.
  """
  def click_centered(session, selector) do
    eval_js(
      session,
      ~s|document.querySelector(arguments[0]).scrollIntoView({block: "center"}); return true|,
      [selector]
    )

    Wallaby.Browser.click(session, Wallaby.Query.css(selector))
  end

  @doc "Reads a computed CSS property of the first element matching `selector`."
  def computed_style(session, selector, property) do
    eval_js(
      session,
      """
      const el = document.querySelector(arguments[0]);
      return el ? getComputedStyle(el).getPropertyValue(arguments[1]) : null;
      """,
      [selector, property]
    )
  end

  @doc "Polls `fun` until it returns a truthy value (or fails after `timeout` ms)."
  def eventually(fun, timeout \\ 3_000, interval \\ 50) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_eventually(fun, deadline, interval)
  end

  defp do_eventually(fun, deadline, interval) do
    case fun.() do
      result when result not in [nil, false] ->
        result

      _ ->
        if System.monotonic_time(:millisecond) > deadline do
          flunk("condition was not met in time")
        else
          Process.sleep(interval)
          do_eventually(fun, deadline, interval)
        end
    end
  end
end
