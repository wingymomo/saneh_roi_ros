defmodule SanehRoiRosWeb.Features.RolesTest do
  @moduledoc """
  What each role may open, in a real browser. The role comes from the
  `"staff_role"` session key (see `SanehRoiRosWeb.StaffAccess`), written as a
  signed cookie by `sign_in_as/2`.
  """
  use SanehRoiRosWeb.FeatureCase, async: false

  import SanehRoiRos.MenuFixtures

  @owner_only ~w(sales accounts settings)

  setup do
    %{item: item_fixture()}
  end

  defp phone_session(session), do: set_viewport(session, phone())

  feature "staff is sent back from every menu-management page", %{session: session, item: item} do
    session = session |> phone_session() |> sign_in_as("staff")

    for path <- ["/menu", "/menu/new", "/menu/#{item.id}/edit"] do
      session
      |> visit(path)
      |> await_live("order-tables")
      |> assert_has(css("#flash-error"))

      assert current_path(session) == "/"
    end

    assert_has(session, css("#menu-manage", count: 0))
  end

  feature "staff takes orders, and the greyed-out nav items explain why",
          %{session: session} do
    session = session |> phone_session() |> sign_in_as("staff") |> visit_live("/", "order-tables")

    # only รับออเดอร์ is a real link
    assert_has(session, css("a#bottom-nav-orders[href='/']"))

    for key <- ["menu" | @owner_only] do
      assert_has(session, css("#bottom-nav-#{key}[aria-disabled='true']:not([href])"))
    end

    click_centered(session, "#bottom-nav-menu")
    assert_has(session, css("[data-toast-id='toast']"))
    assert current_path(session) == "/"

    # ordering itself is open to staff
    click_centered(session, "#tables-1")
    await_live(session, "order-menu")
    assert current_path(session) == "/tables/1/menu"
  end

  feature "a manager manages the menu but not the owner's pages",
          %{session: session, item: item} do
    session =
      session |> phone_session() |> sign_in_as("manager") |> visit_live("/", "order-tables")

    assert_has(session, css("a#bottom-nav-menu[href='/menu']"))

    for key <- @owner_only do
      assert_has(session, css("#bottom-nav-#{key}[aria-disabled='true']"))
    end

    click_centered(session, "#bottom-nav-menu")
    await_live(session, "menu-manage")

    click_centered(session, "#bottom-nav-sales")
    assert_has(session, css("[data-toast-id='toast']"))
    assert current_path(session) == "/menu"

    visit_live(session, "/menu/#{item.id}/edit", "menu-form")
  end

  feature "the owner (the default until login exists) can open every built page",
          %{session: session, item: item} do
    session = session |> phone_session() |> visit_live("/", "order-tables")

    for key <- ["orders", "menu"] do
      assert_has(session, css("a#bottom-nav-#{key}[href]:not([aria-disabled])"))
    end

    # Not built yet: grey, with a toast instead of a 404.
    for key <- @owner_only do
      assert_has(session, css("#bottom-nav-#{key}[aria-disabled='true']"))
    end

    click_centered(session, "#bottom-nav-sales")
    assert_has(session, css("[data-toast-id='toast']", text: "ยอดขาย ยังไม่เปิดใช้งาน"))
    assert current_path(session) == "/"

    visit_live(session, "/menu/#{item.id}/edit", "menu-form")

    session = sign_in_as(session, "owner")
    visit_live(session, "/menu", "menu-manage")
  end
end
