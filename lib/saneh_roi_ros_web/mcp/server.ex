defmodule SanehRoiRosWeb.MCP.Server do
  @moduledoc """
  The shop's MCP server, served over Streamable HTTP at `/mcp`.

  Lets an AI assistant ask about the shop, e.g. how many orders were placed
  today. Every tool only reads.
  """
  use Anubis.Server,
    name: "saneh-roi-ros",
    version: "0.1.0",
    capabilities: [:tools]

  component(SanehRoiRosWeb.MCP.CountOrders)

  @impl true
  def init(_client_info, frame), do: {:ok, frame}
end
