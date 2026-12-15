defmodule SanehRoiRosWeb.UiSdkHelpers do
  @moduledoc """
  Drives ui-sdk controls in LiveView tests the way the `UiChange` hook in
  `assets/js/ui_sdk.js` does: the element's `data-event`, its `phx-value-*`
  attributes and the requested `value`, pushed with `render_hook/3`.
  """

  import Phoenix.LiveViewTest

  @doc "Changes the ui-sdk control matched by `selector`, as a tap would."
  def ui_change(view, selector, value \\ nil) do
    [attrs | _] =
      view
      |> element(selector)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attributes()

    attrs = Map.new(attrs)

    params =
      for {"phx-value-" <> key, v} <- attrs, into: %{"value" => value}, do: {key, v}

    view |> element(selector) |> render_hook(Map.fetch!(attrs, "data-event"), params)
  end
end
