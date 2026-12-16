defmodule SanehRoiRosWeb.SentryTest do
  use SanehRoiRosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  setup do
    Sentry.Test.setup_sentry()
  end

  # The crash is on purpose: keep its report out of the test output.
  @tag :capture_log
  test "a LiveView that crashes is reported to Sentry, with its URL and breadcrumbs", %{
    conn: conn
  } do
    # The view is linked to the test: its crash must not take the test down.
    Process.flag(:trap_exit, true)
    {:ok, view, _html} = live(conn, ~p"/")
    :ok = Sentry.Test.allow_sentry_reports(self(), view.pid)

    # The tables screen handles no such message, so its handle_info/2 crashes.
    ref = Process.monitor(view.pid)
    send(view.pid, :not_a_message_it_handles)
    assert_receive {:DOWN, ^ref, :process, _pid, _reason}

    assert [%Sentry.Event{} = event] = Sentry.Test.pop_sentry_reports()
    assert %FunctionClauseError{function: :handle_info} = event.original_exception
    assert URI.parse(event.request.url).path == "/"

    assert event.breadcrumbs |> Enum.map(& &1.category) |> Enum.member?("web.live_view.info")
  end
end
