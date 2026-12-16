defmodule SanehRoiRos.PrintingHelpers do
  @moduledoc """
  Stand-in kitchen printers for tests. The printer is a named process, so the
  tests that start one must not be async.
  """

  import ExUnit.Callbacks

  alias Escpos.Transport.Buffer
  alias SanehRoiRos.Printing

  @doc "Starts a printer that keeps what it is sent in memory; returns the buffer."
  def printing_to_memory do
    {:ok, agent} = Buffer.start_link()
    start_printer(transport: {:buffer, agent: agent})
    agent
  end

  @doc """
  Starts a printer that is switched off: nothing listens on its port, so every
  write comes back `{:error, :disconnected}`.
  """
  def printer_switched_off do
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)

    start_printer(transport: {:tcp, host: "127.0.0.1", port: port, connect_timeout: 200})
  end

  defp start_printer(config) do
    configured = Application.get_env(:saneh_roi_ros, :printer)
    on_exit(fn -> Application.put_env(:saneh_roi_ros, :printer, configured) end)

    Application.put_env(:saneh_roi_ros, :printer, Keyword.merge(configured, config))
    Enum.each(Printing.child_specs(), &start_supervised!/1)
  end
end
