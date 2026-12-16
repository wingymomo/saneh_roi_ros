defmodule SanehRoiRosWeb.MCP.ServerTest do
  # Not async: sending to the kitchen shares the shop's queue counter for the day.
  use SanehRoiRosWeb.ConnCase, async: false

  import SanehRoiRos.MenuFixtures

  alias SanehRoiRos.{Menu, Orders}

  @protocol "2025-06-18"

  defp rpc(conn, session, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put_req_header("accept", "application/json, text/event-stream")
    |> put_req_header("mcp-protocol-version", @protocol)
    |> then(&if(session, do: put_req_header(&1, "mcp-session-id", session), else: &1))
    |> post("/mcp", JSON.encode!(body))
  end

  # The server may answer with plain JSON or a single SSE `data:` frame.
  defp decode(conn) do
    case Regex.run(~r/^data: (.+)$/m, conn.resp_body) do
      [_, data] -> JSON.decode!(data)
      nil -> JSON.decode!(conn.resp_body)
    end
  end

  defp session(conn) do
    conn =
      rpc(conn, nil, %{
        jsonrpc: "2.0",
        id: 1,
        method: "initialize",
        params: %{
          protocolVersion: @protocol,
          capabilities: %{},
          clientInfo: %{name: "test", version: "0"}
        }
      })

    assert conn.status == 200
    [session] = get_resp_header(conn, "mcp-session-id")
    rpc(build_conn(), session, %{jsonrpc: "2.0", method: "notifications/initialized"})
    session
  end

  defp call(session, name, args) do
    conn =
      rpc(build_conn(), session, %{
        jsonrpc: "2.0",
        id: 2,
        method: "tools/call",
        params: %{name: name, arguments: args}
      })

    assert conn.status == 200
    decode(conn)["result"]
  end

  setup %{conn: conn} do
    item = item_fixture()
    table = Orders.get_table_by_number!(1)
    {:ok, _} = Orders.add_line(table, item, hd(item.price_variants).id, %{})
    {:ok, _} = Orders.send_to_kitchen(table)
    %{session: session(conn)}
  end

  test "lists the count_orders tool", %{session: session} do
    conn = rpc(build_conn(), session, %{jsonrpc: "2.0", id: 3, method: "tools/list"})

    assert [%{"name" => "count_orders", "annotations" => %{"readOnlyHint" => true}}] =
             decode(conn)["result"]["tools"]
  end

  test "counts today's orders by default", %{session: session} do
    today = Date.to_iso8601(Menu.today())

    assert %{
             "isError" => false,
             "structuredContent" => %{"date" => ^today, "placed" => 1, "open" => 1, "paid" => 0}
           } = call(session, "count_orders", %{})
  end

  test "counts another day", %{session: session} do
    assert %{"structuredContent" => %{"date" => "2020-01-01", "placed" => 0}} =
             call(session, "count_orders", %{date: "2020-01-01"})
  end

  test "rejects a date it cannot read", %{session: session} do
    assert %{"isError" => true} = call(session, "count_orders", %{date: "yesterday"})
  end
end
