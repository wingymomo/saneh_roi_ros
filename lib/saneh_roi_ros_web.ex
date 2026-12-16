defmodule SanehRoiRosWeb do
  @moduledoc """
  The entrypoint for defining your web interface, such
  as controllers, components, channels, and so on.

  This can be used in your application as:

      use SanehRoiRosWeb, :controller
      use SanehRoiRosWeb, :html

  The definitions below will be executed for every controller,
  component, etc, so keep them short and clean, focused
  on imports, uses and aliases.

  Do NOT define functions inside the quoted expressions
  below. Instead, define additional modules and import
  those modules here.
  """

  def static_paths, do: ~w(assets fonts images favicon.ico robots.txt)

  def router do
    quote do
      use Phoenix.Router, helpers: false

      # Import common connection and controller functions to use in pipelines
      import Plug.Conn
      import Phoenix.Controller
      import Phoenix.LiveView.Router
    end
  end

  def channel do
    quote do
      use Phoenix.Channel
    end
  end

  def controller do
    quote do
      use Phoenix.Controller, formats: [:html, :json]

      use Gettext, backend: SanehRoiRosWeb.Gettext

      import Plug.Conn

      unquote(verified_routes())
    end
  end

  def live_view do
    quote do
      use Phoenix.LiveView

      # Request URL, user agent, IP and breadcrumbs of the view's events, on
      # anything a LiveView reports to Sentry.
      on_mount Sentry.LiveViewHook

      if Application.compile_env(:saneh_roi_ros, :sql_sandbox, false) do
        on_mount SanehRoiRosWeb.LiveSandbox
      end

      unquote(html_helpers())
    end
  end

  def live_component do
    quote do
      use Phoenix.LiveComponent

      unquote(html_helpers())
    end
  end

  def html do
    quote do
      use Phoenix.Component

      # Import convenience functions from controllers
      import Phoenix.Controller,
        only: [get_csrf_token: 0, view_module: 1, view_template: 1]

      # Include general helpers for rendering HTML
      unquote(html_helpers())
    end
  end

  defp html_helpers do
    quote do
      # Translation
      use Gettext, backend: SanehRoiRosWeb.Gettext

      # HTML escaping functionality
      import Phoenix.HTML
      # Core UI components
      import SanehRoiRosWeb.CoreComponents
      import SanehRoiRosWeb.CategoryTabs
      import SanehRoiRosWeb.OptionGroupRow, only: [option_group_row: 1]
      import SanehRoiRosWeb.TableTile
      import SanehRoiRosWeb.RoleTag, only: [role_tag: 1]
      import SanehRoiRosWeb.MenuTag, only: [menu_tag: 1]
      import SanehRoiRosWeb.QuickAdd, only: [quick_add_button: 1]
      import SanehRoiRosWeb.Toast, only: [app_toast: 1]
      import SanehRoiRosWeb.MainNav, only: [main_nav: 1]
      import SanehRoiRosWeb.OrderBar
      import SanehRoiRosWeb.Login
      import SanehRoiRosWeb.ButtonRow
      # Design-system components, called as <UI.button>, <UI.chip>, ...
      use SanehRoiRosUI

      # Common modules used in templates
      alias Phoenix.LiveView.JS
      alias SanehRoiRosWeb.Layouts

      # Routes generation with the ~p sigil
      unquote(verified_routes())
    end
  end

  def verified_routes do
    quote do
      use Phoenix.VerifiedRoutes,
        endpoint: SanehRoiRosWeb.Endpoint,
        router: SanehRoiRosWeb.Router,
        statics: SanehRoiRosWeb.static_paths()
    end
  end

  @doc """
  When used, dispatch to the appropriate controller/live_view/etc.
  """
  defmacro __using__(which) when is_atom(which) do
    apply(__MODULE__, which, [])
  end
end
