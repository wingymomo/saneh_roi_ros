defmodule Mix.Tasks.Printer.Test do
  @shortdoc "Prints a test page on the kitchen printer"

  @moduledoc """
  Prints a short test page on the kitchen printer, to find out whether it is
  set up without sending an order:

      mix printer.test

  The printer is the one the app would use (`PRINTER_*` environment variables,
  see `config/runtime.exs`). It is opened just for this page, so the app must
  not be holding it; and when it cannot be reached, this says why — `:access`
  for a missing udev rule, `:no_device` when it is unplugged.
  """
  use Mix.Task

  alias SanehRoiRos.Printing

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.config")
    {:ok, _apps} = Application.ensure_all_started(:escpos)

    case Printing.print_test_page() do
      :ok ->
        Mix.shell().info("Sent a test page to #{inspect(Printing.transport())}.")

      {:error, reason} ->
        Mix.raise("""
        The test page did not print: #{inspect(reason)}
        #{Printing.describe_error(reason)}\
        """)
    end
  end
end
