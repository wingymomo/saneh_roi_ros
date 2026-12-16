# Browser (Wallaby) tests are tagged :feature. They need Chrome and a
# matching chromedriver on PATH (`mise install`, see mise.toml, or
# CHROMEDRIVER_PATH); without them they are skipped instead of failing
# the whole suite.
exclude =
  case Application.ensure_all_started(:wallaby) do
    {:ok, _} ->
      Application.put_env(:wallaby, :base_url, SanehRoiRosWeb.Endpoint.url())
      []

    {:error, _reason} ->
      IO.puts(:stderr, """
      [wallaby] could not start: no chromedriver matching your Chrome on PATH
      (run `mise install`, or set CHROMEDRIVER_PATH) — skipping :feature tests
      """)

      [:feature]
  end

# Rendering a kitchen ticket shells out to pango-view. Where it is missing the
# tests that put a round on paper are skipped, so the suite still runs on a
# machine that never prints anything.
exclude = if System.find_executable("pango-view"), do: exclude, else: [:pango | exclude]

ExUnit.start(exclude: exclude)
Ecto.Adapters.SQL.Sandbox.mode(SanehRoiRos.Repo, :manual)
