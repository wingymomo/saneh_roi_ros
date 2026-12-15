defmodule SanehRoiRosWeb.OrderLive.Menu do
  @moduledoc """
  Choosing what a table orders.

    * `:menu` — the category tabs. Each category has the layout of its mockup:
      ก๋วยเตี๋ยว tiles (0b), ข้าว cards (0f), กับข้าว rows (0g), เพิ่มเติม and
      ขนมถุง counters (0h2, 0h), เครื่องดื่ม steppers and price buttons (0d).
    * `:item` — the options sheet of one item (0c, 0c3).
    * `:edit_line` — the same sheet for a line that is not sent yet (0i-3).
  """
  use SanehRoiRosWeb, :live_view

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Menu.{Item, Option, OptionGroup}
  alias SanehRoiRos.Orders
  alias SanehRoiRosWeb.Toast

  @drinks "เครื่องดื่ม"
  @noodles "ก๋วยเตี๋ยว"
  @rice "ข้าว"
  @sides "กับข้าว"
  @extras "เพิ่มเติม"
  @snacks "ขนมถุง"
  @brewed "น้ำชง"

  @impl true
  def mount(%{"number" => number}, _session, socket) do
    if connected?(socket), do: Orders.subscribe()
    table = Orders.get_table_by_number!(number)

    {:ok,
     socket
     |> assign(:table, table)
     |> assign(:page_title, "โต๊ะ #{table.number}")
     |> assign(:categories, Menu.list_categories())
     |> assign(:category, nil)
     |> assign(:list_style, :rows)
     |> assign(:search, "")
     |> assign(:search_form, to_form(%{"q" => ""}, as: :search))
     |> assign(:added_ids, [])
     |> stream(:entries, [])
     |> load_order()}
  end

  defp load_order(socket) do
    order = Orders.get_open_order(socket.assigns.table)

    socket
    |> assign(:drafts, Orders.draft_lines(order))
    |> assign(:has_rounds, order != nil and order.rounds != [])
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :menu, params) do
    socket
    |> assign(:category, pick_category(socket.assigns.categories, params["category"]))
    |> load_entries()
  end

  defp apply_action(socket, :item, %{"item_id" => id}) do
    item = Menu.get_item!(id)

    cond do
      not Menu.sold_out?(item, Menu.today()) ->
        socket
        |> assign(:line, nil)
        |> assign(:added_ids, [])
        |> start_line(item, first_variant_id(item), %{}, "", false)

      # A patch on the static render becomes a redirect that drops the toast:
      # show the item's category, and patch once connected.
      not connected?(socket) ->
        socket
        |> assign(:live_action, :menu)
        |> apply_action(:menu, %{"category" => to_string(item.category_id)})

      true ->
        socket
        |> Toast.put("#{item.name} หมดวันนี้")
        |> push_patch(to: menu_path(socket, item.category_id))
    end
  end

  defp apply_action(socket, :edit_line, %{"line_id" => id}) do
    table = socket.assigns.table

    case Orders.get_draft_line(table, id) do
      %{menu_item_id: item_id} = line when not is_nil(item_id) ->
        item = Menu.get_item!(item_id)

        socket
        |> assign(:line, line)
        |> assign(:added_ids, [])
        |> start_line(
          item,
          line.price_variant_id || first_variant_id(item),
          Orders.line_picks(line),
          line.note || "",
          line.takeaway
        )

      _ ->
        push_navigate(socket, to: ~p"/tables/#{table.number}")
    end
  end

  defp pick_category([first | _] = categories, id) do
    Enum.find(categories, first, &(to_string(&1.id) == id))
  end

  defp pick_category([], _id), do: nil

  defp first_variant_id(%Item{price_variants: [variant | _]}), do: variant.id

  defp start_line(socket, item, variant_id, picks, note, takeaway) do
    socket
    |> assign(:item, item)
    |> assign(:variant_id, variant_id)
    |> assign(:picks, picks)
    |> assign(:takeaway, takeaway)
    |> assign(:line_form, to_form(%{"note" => note}, as: :line))
  end

  defp menu_path(socket, category_id) do
    ~p"/tables/#{socket.assigns.table.number}/menu?#{[category: category_id]}"
  end

  # ---------------------------------------------------------------- menu list

  defp load_entries(socket) do
    %{category: category, search: search, drafts: drafts} = socket.assigns
    today = Menu.today()
    searching? = String.trim(search) != ""

    items =
      cond do
        searching? -> Menu.list_items(nil, search: search)
        category -> Menu.list_items(category.id)
        true -> []
      end

    rows = Enum.flat_map(items, &entries_for(&1, drafts, today))
    name = if searching? or is_nil(category), do: nil, else: category.name

    socket
    |> assign(:list_style, list_style(name))
    |> stream(:entries, with_headings(name, rows), reset: true)
  end

  defp list_style(@noodles), do: :tiles
  defp list_style(@rice), do: :cards
  defp list_style(@drinks), do: :table
  defp list_style(_name), do: :rows

  defp entries_for(item, drafts, today) do
    lines = Enum.filter(drafts, &(&1.menu_item_id == item.id))
    sold_out = Menu.sold_out?(item, today)

    base = %{
      id: item.id,
      item: item,
      sold_out: sold_out,
      count: Orders.count(lines),
      plain: plain_counts(item, lines)
    }

    case kind(item) do
      :per_variant ->
        for variant <- item.price_variants do
          base
          |> Map.merge(%{id: "#{item.id}-#{variant.id}", kind: :counter, variant: variant})
          |> Map.merge(%{title: "#{item.name} #{variant.price} บาท", price_in_title: true})
        end

      :counter ->
        [variant] = item.price_variants
        [Map.merge(base, %{kind: :counter, variant: variant, title: item.name})]

      kind ->
        [Map.put(base, :kind, kind)]
    end
  end

  defp plain_counts(item, lines) do
    Map.new(item.price_variants, fn variant ->
      {variant.id,
       lines
       |> Enum.filter(&Orders.plain_line?(&1, item.id, variant.id))
       |> Orders.count()}
    end)
  end

  defp kind(%Item{item_option_groups: [_ | _]}), do: :options
  defp kind(%Item{drink_group: @brewed}), do: :steppers
  defp kind(%Item{drink_group: group}) when is_binary(group), do: :prices
  defp kind(%Item{price_variants: [_single]}), do: :counter
  defp kind(%Item{category: %{name: @snacks}}), do: :per_variant
  defp kind(%Item{}), do: :prices

  defp with_headings(@noodles, rows), do: [heading("เลือกน้ำซุป", nil) | rows]
  defp with_headings(@rice, rows), do: [heading(@rice, "แตะเมนู = เลือกตัวเลือก") | rows]
  defp with_headings(@sides, rows), do: [heading(@sides, "แตะเมนู = เลือกขนาด/ตัวเลือก") | rows]

  defp with_headings(@extras, rows), do: [heading(@extras, "กด + ตามจำนวน", :lg) | rows]

  defp with_headings(@snacks, rows) do
    [heading(@snacks, "แยกตามราคา · กด + ตามจำนวนถุง", :lg) | rows]
  end

  defp with_headings(@drinks, rows) do
    rows
    |> Enum.group_by(& &1.item.drink_group)
    |> Enum.sort_by(fn {group, _} -> drink_order(group) end)
    |> Enum.flat_map(fn {group, group_rows} -> drink_section(group, group_rows) end)
  end

  defp with_headings(_name, rows), do: rows

  defp heading(title, hint, size \\ :sm) do
    %{id: "heading-#{title}", kind: :heading, title: title, hint: hint, size: size}
  end

  # The order of the sections in screen 0d.
  defp drink_order(group) do
    order = ~w(น้ำชง น้ำเปล่า น้ำอัดลม)
    Enum.find_index(order, &(&1 == group)) || length(order)
  end

  defp drink_section(@brewed, rows) do
    columns =
      rows
      |> Enum.flat_map(& &1.item.price_variants)
      |> Enum.uniq_by(& &1.name)

    [
      heading(@brewed, "กด + เพิ่ม · − ลด", :lg),
      %{id: "brewed-columns", kind: :stepper_columns, columns: columns}
      | Enum.map(rows, &Map.put(&1, :columns, columns))
    ] ++
      [%{id: "brewed-note", kind: :note, text: "ช่องที่สั่งแล้วขอบเขียวเข้ม · ลดจนเหลือ 0 = ยกเลิก"}]
  end

  defp drink_section(group, rows) do
    columns =
      rows
      |> Enum.flat_map(& &1.item.price_variants)
      |> Enum.map(& &1.name)
      |> Enum.uniq()

    multiple? = length(columns) > 1
    rows = Enum.map(rows, &Map.merge(&1, %{columns: columns, labelled: not multiple?}))

    if multiple? do
      [%{id: "columns-#{group}", kind: :price_columns, title: group, columns: columns} | rows]
    else
      rows
    end
  end

  # ---------------------------------------------------------------- events: menu

  @impl true
  def handle_event("category", %{"category" => name}, socket) do
    case Enum.find(socket.assigns.categories, &(&1.name == name)) do
      nil ->
        {:noreply, socket}

      category ->
        {:noreply,
         socket
         |> assign(:search, "")
         |> assign(:search_form, to_form(%{"q" => ""}, as: :search))
         |> push_patch(to: menu_path(socket, category.id))}
    end
  end

  def handle_event("search", %{"search" => %{"q" => q}}, socket) do
    {:noreply,
     socket
     |> assign(:search, q)
     |> assign(:search_form, to_form(%{"q" => q}, as: :search))
     |> load_entries()}
  end

  def handle_event("soon", %{"feature" => feature}, socket) do
    {:noreply, Toast.put(socket, "#{feature} ยังไม่เปิดใช้งาน")}
  end

  def handle_event("step", %{"item" => item, "variant" => variant, "delta" => delta}, socket) do
    item = Menu.get_item!(item)
    result = Orders.step_item(socket.assigns.table, item, to_int(variant), to_int(delta))
    {:noreply, socket |> toast_error(result, item) |> refresh_menu()}
  end

  def handle_event("tap", %{"item" => item, "variant" => variant}, socket) do
    item = Menu.get_item!(item)
    variant_id = to_int(variant)

    case Orders.step_item(socket.assigns.table, item, variant_id, 1) do
      {:ok, line} ->
        {:noreply,
         socket
         |> Toast.put("เพิ่ม #{line.item_name} #{line.variant_name} แล้ว",
           action: "ยกเลิก",
           on_action: "undo_tap",
           meta: %{item: item.id, variant: variant_id}
         )
         |> refresh_menu()}

      result ->
        {:noreply, socket |> toast_error(result, item) |> refresh_menu()}
    end
  end

  def handle_event("undo_tap", _params, socket) do
    case socket.assigns.toast do
      %{meta: %{item: item_id, variant: variant_id}} ->
        Orders.step_item(socket.assigns.table, Menu.get_item!(item_id), variant_id, -1)
        {:noreply, socket |> Toast.clear() |> refresh_menu()}

      _ ->
        {:noreply, socket}
    end
  end

  # ---------------------------------------------------------------- events: options

  def handle_event("pick_variant", %{"id" => id}, socket) do
    {:noreply, assign(socket, :variant_id, to_int(id))}
  end

  def handle_event("pick_option", %{"group" => group_id, "option" => option_id}, socket) do
    group = find_group(socket.assigns.item, to_int(group_id))
    option_id = to_int(option_id)
    picked = Map.get(socket.assigns.picks, group.id, %{})

    cond do
      Map.has_key?(picked, option_id) ->
        {:noreply, put_picked(socket, group, Map.delete(picked, option_id))}

      not group.multi ->
        {:noreply, put_picked(socket, group, %{option_id => 1})}

      group.max_select && map_size(picked) >= group.max_select ->
        {:noreply, Toast.put(socket, "#{group.name} เลือกได้สูงสุด #{group.max_select} อย่าง")}

      true ->
        {:noreply, put_picked(socket, group, Map.put(picked, option_id, 1))}
    end
  end

  def handle_event(
        "step_option",
        %{"group" => group_id, "option" => option_id, "delta" => delta},
        socket
      ) do
    group = find_group(socket.assigns.item, to_int(group_id))
    option_id = to_int(option_id)
    picked = Map.get(socket.assigns.picks, group.id, %{})
    quantity = max(Map.get(picked, option_id, 0) + to_int(delta), 0)

    picked =
      if quantity == 0,
        do: Map.delete(picked, option_id),
        else: Map.put(picked, option_id, quantity)

    {:noreply, put_picked(socket, group, picked)}
  end

  def handle_event("line_form", %{"line" => params}, socket) do
    {:noreply, assign(socket, :line_form, to_form(params, as: :line))}
  end

  def handle_event("toggle_takeaway", _params, socket) do
    {:noreply, update(socket, :takeaway, &(!&1))}
  end

  def handle_event("add_line", params, socket) do
    socket = keep_note(socket, params)

    case save_line(socket) do
      {:ok, _line} -> {:noreply, after_save(socket)}
      {:error, :not_draft} -> {:noreply, line_gone(socket)}
      error -> {:noreply, toast_error(socket, error, socket.assigns.item)}
    end
  end

  # The next bowl starts from this one's choices, so staff change only what differs.
  def handle_event("add_another", _params, socket) do
    %{item: item, variant_id: variant_id, picks: picks} = socket.assigns

    case save_line(socket) do
      {:ok, line} ->
        {:noreply,
         socket
         |> load_order()
         |> update(:added_ids, &Enum.uniq(&1 ++ [line.id]))
         |> start_line(item, variant_id, picks, "", false)}

      error ->
        {:noreply, toast_error(socket, error, item)}
    end
  end

  def handle_event("remove_bowl", %{"id" => id}, socket) do
    id = to_int(id)

    case Enum.find(socket.assigns.drafts, &(&1.id == id)) do
      nil -> :ok
      line -> Orders.change_quantity(socket.assigns.table, id, -line.quantity)
    end

    {:noreply, socket |> load_order() |> update(:added_ids, &List.delete(&1, id))}
  end

  defp keep_note(socket, %{"line" => params}) do
    assign(socket, :line_form, to_form(params, as: :line))
  end

  defp keep_note(socket, _params), do: socket

  defp save_line(socket) do
    %{table: table, item: item, variant_id: variant_id, picks: picks, line: line} = socket.assigns
    opts = [note: socket.assigns.line_form[:note].value, takeaway: socket.assigns.takeaway]

    if line do
      Orders.update_line(line, item, variant_id, picks, opts)
    else
      Orders.add_line(table, item, variant_id, picks, opts)
    end
  end

  defp after_save(%{assigns: %{line: nil, item: item}} = socket) do
    socket |> load_order() |> push_patch(to: menu_path(socket, item.category_id))
  end

  defp after_save(socket) do
    push_navigate(socket, to: ~p"/tables/#{socket.assigns.table.number}")
  end

  # The line being edited was sent or removed on another device.
  defp line_gone(socket) do
    socket
    |> put_flash(:line_gone, "true")
    |> push_navigate(to: ~p"/tables/#{socket.assigns.table.number}")
  end

  defp put_picked(socket, group, picked) do
    assign(socket, :picks, Map.put(socket.assigns.picks, group.id, picked))
  end

  defp find_group(%Item{item_option_groups: links}, id) do
    Enum.find_value(links, &(&1.option_group.id == id && &1.option_group))
  end

  defp refresh_menu(socket), do: socket |> load_order() |> load_entries()

  defp toast_error(socket, {:error, :sold_out}, item) do
    Toast.put(socket, "#{item.name} หมดวันนี้")
  end

  defp toast_error(socket, {:error, {:missing, group}}, _item) do
    Toast.put(socket, "เลือก#{group.name}ก่อน")
  end

  defp toast_error(socket, _result, _item), do: socket

  defp to_int(value) when is_integer(value), do: value
  defp to_int(value) when is_binary(value), do: String.to_integer(value)

  @impl true
  def handle_info(:orders_changed, %{assigns: %{live_action: :menu}} = socket) do
    {:noreply, refresh_menu(socket)}
  end

  def handle_info(
        :orders_changed,
        %{assigns: %{live_action: :edit_line, line: %{id: line_id}}} = socket
      ) do
    socket = load_order(socket)

    if Enum.any?(socket.assigns.drafts, &(&1.id == line_id)) do
      {:noreply, socket}
    else
      {:noreply, line_gone(socket)}
    end
  end

  def handle_info(:orders_changed, socket), do: {:noreply, load_order(socket)}

  # ---------------------------------------------------------------- render: menu

  @impl true
  def render(%{live_action: :menu} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} bare>
      <UI.screen id="order-menu" class="md:pl-24 lg:pl-56">
        <:top>
          <UI.top_bar
            title={"โต๊ะ #{@table.number}"}
            back={if(@has_rounds, do: ~p"/tables/#{@table.number}", else: ~p"/")}
          >
            <:actions>
              <button
                id="move-table"
                type="button"
                aria-disabled="true"
                phx-click="soon"
                phx-value-feature="ย้ายโต๊ะ"
                class="h-11 cursor-pointer rounded-sm border-[1.5px] border-border bg-surface px-3 text-[14px] font-semibold opacity-55"
              >
                ย้ายโต๊ะ
              </button>
            </:actions>
          </UI.top_bar>
          <.form
            for={@search_form}
            id="order-search"
            phx-change="search"
            phx-submit="search"
            class="relative mx-4 mt-1 mb-2 md:mx-6 md:max-w-md lg:mx-8"
          >
            <.icon
              name="hero-magnifying-glass"
              class="pointer-events-none absolute top-1/2 left-3 size-[18px] -translate-y-1/2 text-text-muted"
            />
            <ui-input class="contents">
              <input
                type="search"
                id="order-search-q"
                name={@search_form[:q].name}
                value={@search_form[:q].value}
                placeholder="ค้นหา หรือพิมพ์ย่อ เช่น ตก, ตย, ขาหมู"
                aria-label="ค้นหาเมนู"
                autocomplete="off"
                phx-debounce="200"
                class={[
                  "h-11 w-full rounded-md border-[1.5px] border-border bg-surface pr-3.5 pl-10 text-[16px] text-primary",
                  "outline-none transition-colors duration-150 placeholder:text-[15px] placeholder:text-icon-muted",
                  "focus:border-2 focus:border-primary focus:bg-surface-white"
                ]}
              />
            </ui-input>
          </.form>
          <.category_tabs
            id="order-tabs"
            class="md:px-6 lg:px-8"
            categories={Enum.map(@categories, & &1.name)}
            active={@search == "" && @category && @category.name}
            on_select="category"
          />
        </:top>

        <div id="order-entries" phx-update="stream" class={entries_class(@list_style)}>
          <.menu_entry
            :for={{dom_id, entry} <- @streams.entries}
            id={dom_id}
            entry={entry}
            layout={@list_style}
            table={@table}
          />
          <div
            id="order-entries-empty"
            class="col-span-full hidden rounded-lg border-[1.5px] border-dashed border-border-dashed px-4 py-8 text-center text-[14px] text-text-muted only:block"
          >
            {if @search == "", do: "ยังไม่มีเมนูในหมวดนี้", else: "ไม่พบเมนูที่ค้นหา"}
          </div>
        </div>
      </UI.screen>

      <.order_bar
        :if={@drafts != []}
        count={Orders.count(@drafts)}
        total={Orders.total(@drafts)}
        navigate={~p"/tables/#{@table.number}"}
        class="md:left-28 lg:left-60"
      />
      <.main_nav current={:orders} role={@current_role} class="max-md:hidden" />
      <.app_toast toast={@toast} />
    </Layouts.app>
    """
  end

  # ---------------------------------------------------------------- render: options

  def render(assigns) do
    unit_price = Orders.unit_price(assigns.item, assigns.variant_id, assigns.picks)
    added = Enum.filter(assigns.drafts, &(&1.id in assigns.added_ids))

    assigns =
      assigns
      |> assign(:unit_price, unit_price)
      |> assign(:added, added)
      |> assign(:added_count, Orders.count(added))
      |> assign(:added_total, Orders.total(added))
      |> assign(:missing, Orders.missing_group(assigns.item, assigns.picks))
      |> assign(:noodles?, assigns.item.category.name == @noodles)

    ~H"""
    <Layouts.app flash={@flash} bare>
      <UI.screen
        id="order-item"
        padded={false}
        class="bg-[#4D5A55]! pt-4 md:pl-24 lg:pl-56"
        content_class={[column(), "bg-bg px-5! pt-2.5!"]}
      >
        <:top>
          <div class={[column(), "rounded-t-[24px] bg-bg"]}>
            <div class="flex justify-center pt-2.5">
              <span class="block h-[5px] w-10 rounded-full bg-switch-off" />
            </div>
            <div class="flex items-center gap-2 pt-1.5 pr-2 pl-5">
              <div class="flex flex-1 flex-col">
                <h1 class="text-[22px] leading-[1.25] font-bold">
                  {if @line, do: "แก้ไขรายการ", else: @item.name}
                </h1>
                <span :if={@line} class="text-[13px] text-text-muted">
                  {@line.item_name} · ยังไม่ส่งครัว
                </span>
              </div>
              <.link
                :if={is_nil(@line)}
                id="close-item"
                patch={menu_path(%{assigns: assigns}, @item.category_id)}
                aria-label="ปิด"
                class="flex size-11 items-center justify-center text-primary"
              >
                <.icon name="hero-x-mark" class="size-[22px]" />
              </.link>
              <.link
                :if={@line}
                id="close-item"
                navigate={~p"/tables/#{@table.number}"}
                aria-label="ปิด"
                class="flex size-11 items-center justify-center text-primary"
              >
                <.icon name="hero-x-mark" class="size-[22px]" />
              </.link>
            </div>
            <.added_bowls :if={@added != []} lines={@added} count={@added_count} table={@table} />
            <div :if={@noodles? and is_nil(@line)} class="flex items-center gap-2 px-5 pt-3.5">
              <span
                id="bowl-pill"
                class="flex h-[26px] flex-none items-center rounded-full bg-primary px-2.5 text-[13px] font-bold text-on-primary"
              >
                ชามที่ {@added_count + 1}
              </span>
              <span class="text-[13.5px] text-text-muted">
                {if @added == [],
                  do: "มีคนสั่งเมนูนี้อีก กด \"+ เพิ่ม แล้วสั่งชามต่อ\"",
                  else: "ค่าจากชามที่แล้วติดมา เปลี่ยนแค่ที่ต่าง"}
              </span>
            </div>
          </div>
        </:top>

        <div class="flex flex-col gap-4 pb-3">
          <.option_section
            :for={section <- sections(@item)}
            section={section}
            item={@item}
            variant_id={@variant_id}
            picks={@picks}
          />

          <.form
            for={@line_form}
            id="line-form"
            phx-change="line_form"
            phx-submit="add_line"
            class="flex flex-col gap-2"
          >
            <ui-field id="line-note-field" class="flex flex-col gap-2">
              <ui-field-label id="line-note-label" class="flex items-baseline gap-2">
                <span class="text-[15px] font-bold">หมายเหตุ</span>
                <span class="text-[13px] text-text-muted">ไม่บังคับ · ครัวเห็นด้วย</span>
              </ui-field-label>
              <ui-textarea class="contents">
                <textarea
                  id={@line_form[:note].id}
                  name={@line_form[:note].name}
                  rows="2"
                  placeholder="เช่น แยกน้ำ เส้นนุ่มๆ"
                  class="min-h-16 w-full resize-y rounded-md border-[1.5px] border-border bg-surface px-3.5 py-2.5 text-[16px] text-primary outline-none placeholder:text-[15px] placeholder:text-icon-muted focus:border-2 focus:border-primary focus:bg-surface-white"
                >{Phoenix.HTML.Form.normalize_value("textarea", @line_form[:note].value)}</textarea>
              </ui-textarea>
            </ui-field>
          </.form>

          <div
            :if={is_nil(@line)}
            class="flex min-h-[60px] items-center gap-3 rounded-lg border-[1.5px] border-border bg-surface py-2 pr-2 pl-3"
          >
            <.icon name="hero-shopping-bag" class="size-[22px] flex-none" />
            <span class="flex flex-1 flex-col leading-[1.3]">
              <b class="text-[16px]">ใส่ถุงกลับบ้าน</b>
              <small class="text-[13px] text-text-muted">
                {if @noodles?, do: "ชามนี้ห่อกลับ", else: "รายการนี้ห่อกลับ"} · ไม่มีค่าถุง
              </small>
            </span>
            <UI.switch
              id="line-takeaway"
              touch
              checked={@takeaway}
              aria-label="ใส่ถุงกลับบ้าน"
              on_change="toggle_takeaway"
            />
          </div>
        </div>

        <:bottom>
          <UI.footer_bar
            id="line-footer"
            class="border-t-0! bg-transparent!"
            inner_class={[column(), "border-t border-border-soft bg-bg"]}
          >
            <div class="flex items-center gap-2.5">
              <button
                :if={@noodles? and is_nil(@line)}
                id="add-another"
                type="button"
                disabled={@missing != nil}
                phx-click="add_another"
                class="h-14 flex-1 cursor-pointer rounded-lg border-[1.5px] border-primary bg-surface px-1 text-[15.5px] font-bold disabled:cursor-not-allowed disabled:opacity-50"
              >
                + เพิ่ม แล้วสั่งชามต่อ
              </button>
              <UI.button
                id="add-line"
                variant={:primary}
                disabled={@missing != nil}
                phx-click="add_line"
                class="h-14 flex-1 px-2 text-[17px]"
              >
                {done_label(@missing, @line, @unit_price, @added_total)}
              </UI.button>
            </div>
          </UI.footer_bar>
        </:bottom>
      </UI.screen>

      <.main_nav current={:orders} role={@current_role} class="max-md:hidden" />
      <.app_toast toast={@toast} />
    </Layouts.app>
    """
  end

  defp column, do: "mx-auto w-full max-w-2xl"

  defp entries_class(:tiles) do
    "grid grid-cols-3 gap-2 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6"
  end

  defp entries_class(:cards), do: "grid grid-cols-2 gap-2 md:grid-cols-3 xl:grid-cols-4"
  defp entries_class(:table), do: "flex w-full max-w-2xl flex-col"
  defp entries_class(:rows), do: "grid grid-cols-1 gap-2 md:grid-cols-2 md:gap-3 xl:grid-cols-3"

  defp done_label(%OptionGroup{name: name}, _line, _price, _added), do: "เลือก#{name}ก่อน"
  defp done_label(nil, nil, price, 0), do: "เสร็จ · #{price} บาท"
  defp done_label(nil, nil, price, added), do: "เสร็จ · รวม #{price + added}"
  defp done_label(nil, _line, price, _added), do: "บันทึกการแก้ไข · #{price} บาท"

  # The size comes before the counted options (ไข่), as in screen 0c.
  defp sections(%Item{item_option_groups: links, price_variants: variants}) do
    groups = Enum.map(links, &{:group, &1.option_group})

    if length(variants) > 1 do
      index =
        Enum.find_index(groups, fn {:group, group} -> Orders.counted_group?(group) end) ||
          length(groups)

      List.insert_at(groups, index, :size)
    else
      groups
    end
  end

  # ---------------------------------------------------------------- components

  attr :lines, :list, required: true
  attr :count, :integer, required: true
  attr :table, :map, required: true

  defp added_bowls(assigns) do
    ~H"""
    <div id="added-bowls" class="mx-5 mt-2 flex flex-col gap-1.5 rounded-lg bg-sand p-2.5">
      <div class="flex items-baseline justify-between px-1">
        <b class="text-[14px]">เพิ่มแล้ว {@count} ชาม</b>
        <span class="text-[13px] text-note-text">แตะชามเพื่อแก้</span>
      </div>
      <div
        :for={{line, index} <- Enum.with_index(@lines, 1)}
        id={"added-bowl-#{line.id}"}
        class="flex items-center gap-2.5 rounded-md border-[1.5px] border-border-soft bg-surface-white py-1 pr-1 pl-3"
      >
        <.link
          navigate={~p"/tables/#{@table.number}/lines/#{line.id}/edit"}
          class="flex min-h-11 min-w-0 flex-1 items-center gap-2.5"
        >
          <span class="flex size-[26px] flex-none items-center justify-center rounded-full bg-primary text-[13px] font-bold text-on-primary">
            {index}
          </span>
          <span class="min-w-0 flex-1 text-[14.5px] leading-[1.35]">
            {SanehRoiRos.Orders.OrderItem.details(line)}{if line.quantity > 1,
              do: " ×#{line.quantity}"}
          </span>
          <b class="text-[15px]">{SanehRoiRos.Orders.OrderItem.total(line)}</b>
        </.link>
        <button
          id={"added-bowl-#{line.id}-remove"}
          type="button"
          aria-label={"ลบชามที่ #{index}"}
          phx-click="remove_bowl"
          phx-value-id={line.id}
          class="flex size-11 flex-none cursor-pointer items-center justify-center text-icon-muted"
        >
          <.icon name="hero-x-mark" class="size-[18px]" />
        </button>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :entry, :map, required: true
  attr :layout, :atom, required: true
  attr :table, :map, required: true

  defp menu_entry(%{entry: %{kind: :heading}} = assigns) do
    ~H"""
    <div id={@id} class="col-span-full mt-1 flex items-baseline justify-between gap-2">
      <h2 class={[
        "font-bold",
        if(@entry.size == :lg, do: "text-[18px]", else: "text-[14px] text-text-muted")
      ]}>
        {@entry.title}
      </h2>
      <span :if={@entry.hint} class="text-[13px] text-text-muted">{@entry.hint}</span>
    </div>
    """
  end

  defp menu_entry(%{entry: %{kind: :stepper_columns}} = assigns) do
    ~H"""
    <div id={@id} class="mt-2 flex items-end justify-end gap-2 pb-0.5">
      <UI.col_head
        :for={column <- @entry.columns}
        label={column.name}
        price={column.price}
      />
    </div>
    """
  end

  defp menu_entry(%{entry: %{kind: :price_columns}} = assigns) do
    ~H"""
    <div id={@id} class="mt-3 flex items-end gap-2 pb-0.5">
      <h2 class="min-w-0 flex-1 text-[14px] font-bold text-text-muted">{@entry.title}</h2>
      <span
        :for={column <- @entry.columns}
        class="w-[76px] flex-none text-center text-[12.5px] font-bold text-text-muted"
      >
        {column}
      </span>
    </div>
    """
  end

  defp menu_entry(%{entry: %{kind: :note}} = assigns) do
    ~H"""
    <p id={@id} class="py-1.5 text-[12.5px] text-text-muted">{@entry.text}</p>
    """
  end

  defp menu_entry(%{entry: %{sold_out: true}} = assigns) do
    ~H"""
    <div
      id={@id}
      data-sold-out
      class="flex min-h-16 flex-col justify-center gap-0.5 rounded-lg border-[1.5px] border-border-soft bg-soldout px-2 py-1.5 text-center"
    >
      <span class="text-[15.5px] leading-tight font-semibold opacity-60">{title(@entry)}</span>
      <span class="self-center"><.menu_tag kind={:soldout} /></span>
    </div>
    """
  end

  defp menu_entry(%{entry: %{kind: :options}, layout: :tiles} = assigns) do
    ~H"""
    <.link
      id={@id}
      patch={item_path(@table, @entry)}
      class={[
        "relative flex h-16 flex-col items-center justify-center gap-0.5 rounded-lg px-2 py-1.5 text-center transition-colors",
        entry_border(@entry)
      ]}
    >
      <span class="text-[15.5px] leading-[1.25] font-semibold">{@entry.item.name}</span>
      <span :if={short_name(@entry.item)} class="text-[12.5px] leading-[1.2] text-text-muted">
        {short_name(@entry.item)}
      </span>
      <.ordered_badge :if={@entry.count > 0} id={"#{@id}-count"} count={@entry.count} corner />
    </.link>
    """
  end

  defp menu_entry(%{entry: %{kind: :options}, layout: :cards} = assigns) do
    ~H"""
    <.link
      id={@id}
      patch={item_path(@table, @entry)}
      class={[
        "relative flex min-h-20 flex-col justify-between gap-1 rounded-lg px-3 py-2.5 transition-colors",
        entry_border(@entry)
      ]}
    >
      <span class="flex flex-col gap-px pr-7">
        <span class="text-[16px] leading-[1.3] font-semibold">{@entry.item.name}</span>
        <span :if={first_choices(@entry.item)} class="text-[12.5px] leading-[1.3] text-text-muted">
          {first_choices(@entry.item)}
        </span>
      </span>
      <span class="text-[15px] text-text-muted">
        {Enum.map_join(@entry.item.price_variants, " / ", & &1.price)}
      </span>
      <.ordered_badge :if={@entry.count > 0} id={"#{@id}-count"} count={@entry.count} corner />
    </.link>
    """
  end

  defp menu_entry(%{entry: %{kind: :options}} = assigns) do
    ~H"""
    <.link
      id={@id}
      patch={item_path(@table, @entry)}
      class={[
        "flex min-h-[60px] items-center gap-2.5 rounded-lg py-2 pr-2.5 pl-3.5 transition-colors",
        entry_border(@entry)
      ]}
    >
      <span class="flex min-w-0 flex-1 flex-col leading-[1.3]">
        <span class="text-[16px] font-semibold">{@entry.item.name}</span>
        <span class="truncate text-[13px] text-text-muted">{size_prices(@entry.item)}</span>
      </span>
      <.ordered_badge :if={@entry.count > 0} id={"#{@id}-count"} count={@entry.count} />
      <.icon name="hero-chevron-right" class="size-[18px] flex-none" />
    </.link>
    """
  end

  defp menu_entry(%{entry: %{kind: :steppers}} = assigns) do
    ~H"""
    <div id={@id} class="flex items-center gap-2 border-b border-divider py-1">
      <span class="min-w-0 flex-1 text-[15.5px] leading-[1.2] font-semibold">
        {@entry.item.name}
      </span>
      <%= for column <- Map.get(@entry, :columns, @entry.item.price_variants) do %>
        <% variant = Enum.find(@entry.item.price_variants, &(&1.name == column.name)) %>
        <UI.stepper
          :if={variant}
          id={"#{@id}-#{variant.id}"}
          value={@entry.plain[variant.id]}
          on_change="step"
          params={%{item: @entry.item.id, variant: variant.id}}
          label={"#{@entry.item.name} #{variant.name}"}
        />
        <span :if={!variant} class="w-[124px] flex-none text-center text-disabled-soft">–</span>
      <% end %>
    </div>
    """
  end

  defp menu_entry(%{entry: %{kind: :prices}, layout: :table} = assigns) do
    ~H"""
    <div id={@id} class="flex items-center gap-2 border-b border-divider py-1.5">
      <span class="min-w-0 flex-1 text-[16px] font-semibold">{@entry.item.name}</span>
      <%= for column <- Map.get(@entry, :columns, Enum.map(@entry.item.price_variants, & &1.name)) do %>
        <% variant = Enum.find(@entry.item.price_variants, &(&1.name == column)) %>
        <UI.tally_button
          :if={variant}
          id={"#{@id}-#{variant.id}"}
          label={if(Map.get(@entry, :labelled), do: variant.name)}
          price={variant.price}
          count={@entry.plain[variant.id]}
          aria-label={"#{@entry.item.name} #{variant.name} #{variant.price} บาท"}
          phx-click="tap"
          phx-value-item={@entry.item.id}
          phx-value-variant={variant.id}
        />
        <UI.cell_empty :if={!variant} />
      <% end %>
    </div>
    """
  end

  defp menu_entry(%{entry: %{kind: :prices}} = assigns) do
    ~H"""
    <div
      id={@id}
      class="flex min-h-16 items-center gap-2 rounded-lg border-[1.5px] border-border-soft bg-surface py-1.5 pr-2 pl-4"
    >
      <span class="flex min-w-0 flex-1 flex-col leading-[1.2]">
        <b class="text-[16px]">{@entry.item.name}</b>
        <small class="text-[13px] text-text-muted">แตะราคา = 1 ที่</small>
      </span>
      <UI.tally_button
        :for={variant <- @entry.item.price_variants}
        id={"#{@id}-#{variant.id}"}
        class="w-16!"
        label={if(variant.name != to_string(variant.price), do: variant.name)}
        price={variant.price}
        count={@entry.plain[variant.id]}
        aria-label={"#{@entry.item.name} #{variant.price} บาท"}
        phx-click="tap"
        phx-value-item={@entry.item.id}
        phx-value-variant={variant.id}
      />
    </div>
    """
  end

  defp menu_entry(%{entry: %{kind: :counter}} = assigns) do
    assigns = assign(assigns, :quantity, assigns.entry.plain[assigns.entry.variant.id])

    ~H"""
    <div
      id={@id}
      class={[
        "flex min-h-16 items-center gap-3 rounded-lg py-1.5 pr-2 pl-4",
        entry_border(%{count: @quantity})
      ]}
    >
      <span class="flex min-w-0 flex-1 flex-col leading-[1.2]">
        <b class="text-[16px]">{@entry.title}</b>
        <small :if={counter_caption(@entry, @quantity)} class="text-[13px] text-text-muted">
          {counter_caption(@entry, @quantity)}
        </small>
      </span>
      <.count_control
        id={"#{@id}-qty"}
        size={:lg}
        value={@quantity}
        on_change="step"
        params={%{item: @entry.item.id, variant: @entry.variant.id}}
        label={@entry.title}
      />
    </div>
    """
  end

  attr :id, :string, required: true
  attr :count, :integer, required: true
  attr :corner, :boolean, default: false

  defp ordered_badge(assigns) do
    ~H"""
    <span
      id={@id}
      aria-label={"สั่งแล้ว #{@count}"}
      class={[
        "flex h-6 min-w-6 flex-none items-center justify-center rounded-full bg-primary px-1 text-[13px] font-bold text-on-primary",
        @corner && "absolute top-1.5 right-1.5"
      ]}
    >
      {@count}
    </span>
    """
  end

  attr :id, :string, required: true
  attr :value, :integer, required: true
  attr :on_change, :string, required: true
  attr :params, :map, required: true
  attr :label, :string, required: true
  attr :size, :atom, values: [:md, :lg], default: :md

  # The large − N + of counter rows (ไข่, เพิ่มเติม, ขนมถุง).
  defp count_control(assigns) do
    assigns =
      assign(assigns, :values, Map.new(assigns.params, fn {k, v} -> {"phx-value-#{k}", v} end))

    ~H"""
    <div id={@id} role="group" aria-label={@label} class="flex flex-none items-center gap-3">
      <button
        id={"#{@id}-minus"}
        type="button"
        aria-label={"ลด #{@label}"}
        aria-disabled={to_string(@value == 0)}
        phx-click={if(@value > 0, do: @on_change)}
        phx-value-delta="-1"
        class={[
          if(@size == :lg,
            do: "size-12 rounded-md text-[24px]",
            else: "size-11 rounded-sm text-[22px]"
          ),
          if(@value > 0,
            do: "cursor-pointer bg-primary-tint text-primary",
            else: "cursor-default bg-transparent text-disabled"
          )
        ]}
        {@values}
      >
        −
      </button>
      <span
        id={"#{@id}-value"}
        class={[
          "text-center font-bold",
          if(@size == :lg, do: "min-w-7 text-[22px]", else: "min-w-5 text-[18px]")
        ]}
      >
        {@value}
      </span>
      <button
        id={"#{@id}-plus"}
        type="button"
        aria-label={"เพิ่ม #{@label}"}
        phx-click={@on_change}
        phx-value-delta="1"
        class={[
          "cursor-pointer bg-primary text-on-primary",
          if(@size == :lg,
            do: "size-12 rounded-md text-[24px]",
            else: "size-11 rounded-sm text-[22px]"
          )
        ]}
        {@values}
      >
        +
      </button>
    </div>
    """
  end

  defp counter_caption(%{price_in_title: true}, 0), do: nil

  defp counter_caption(%{price_in_title: true, variant: variant}, quantity) do
    "รวม #{quantity * variant.price} บาท"
  end

  defp counter_caption(%{variant: variant}, 0), do: "#{variant.price} บาท"

  defp counter_caption(%{variant: variant}, quantity) do
    "#{variant.price} บาท · รวม #{quantity * variant.price}"
  end

  defp title(%{title: title}), do: title
  defp title(%{item: item}), do: item.name

  defp item_path(table, entry), do: ~p"/tables/#{table.number}/menu/#{entry.item.id}"

  defp entry_border(%{count: count}) when count > 0,
    do: "border-2 border-primary bg-surface-white"

  defp entry_border(_entry),
    do: "border-[1.5px] border-border-soft bg-surface hover:bg-surface-white"

  defp short_name(%Item{short_names: nil}), do: nil
  defp short_name(%Item{short_names: names}), do: names |> String.split(", ") |> List.last()

  defp size_prices(%Item{price_variants: variants}) do
    Enum.map_join(variants, " · ", &"#{&1.name} #{&1.price}")
  end

  # The main choice under a rice dish, e.g. ไก่ต้ม · ไก่ทอด · ผสม.
  defp first_choices(%Item{item_option_groups: links}) do
    case Enum.find(links, & &1.option_group.required) do
      nil -> nil
      link -> Enum.map_join(link.option_group.options, " · ", & &1.name)
    end
  end

  attr :section, :any, required: true
  attr :item, Item, required: true
  attr :variant_id, :integer, required: true
  attr :picks, :map, required: true

  defp option_section(%{section: :size} = assigns) do
    ~H"""
    <section id="section-size" class="flex flex-col gap-2">
      <.section_title title="ขนาด" caption="เลือก 1" />
      <UI.chips>
        <UI.chip
          :for={variant <- @item.price_variants}
          id={"size-#{variant.id}"}
          selected={variant.id == @variant_id}
          phx-click="pick_variant"
          phx-value-id={variant.id}
        >
          {variant.name} {Orders.unit_price(@item, variant.id, @picks)}
        </UI.chip>
      </UI.chips>
    </section>
    """
  end

  defp option_section(%{section: {:group, group}} = assigns) do
    assigns =
      assigns
      |> assign(:group, group)
      |> assign(:picked, Map.get(assigns.picks, group.id, %{}))
      |> assign(:counted, Orders.counted_group?(group))

    ~H"""
    <section id={"section-group-#{@group.id}"} class="flex flex-col gap-2">
      <.section_title
        title={@group.name}
        caption={group_caption(@group, @counted, @item, @variant_id)}
      />
      <div
        :for={option <- if(@counted, do: @group.options, else: [])}
        class={[
          "flex h-14 items-center gap-3 rounded-md pr-1.5 pl-3.5",
          if(Map.get(@picked, option.id, 0) > 0,
            do: "border-2 border-primary bg-surface-white",
            else: "border-[1.5px] border-border bg-surface"
          )
        ]}
      >
        <span class="flex-1 text-[16px] font-semibold">{option.name}</span>
        <.count_control
          id={"option-#{option.id}"}
          value={Map.get(@picked, option.id, 0)}
          on_change="step_option"
          params={%{group: @group.id, option: option.id}}
          label={option.name}
        />
      </div>
      <UI.chips :if={!@counted}>
        <UI.chip
          :for={option <- @group.options}
          id={"option-#{@group.id}-#{option.id}"}
          selected={Map.has_key?(@picked, option.id)}
          phx-click="pick_option"
          phx-value-group={@group.id}
          phx-value-option={option.id}
        >
          {option.name}
          <span
            :if={option_price(option, @group, @item, @variant_id)}
            class="text-[12.5px] font-semibold opacity-85"
          >
            {option_price(option, @group, @item, @variant_id)}
          </span>
        </UI.chip>
      </UI.chips>
    </section>
    """
  end

  attr :title, :string, required: true
  attr :caption, :string, required: true

  defp section_title(assigns) do
    ~H"""
    <div class="flex items-baseline gap-2">
      <h2 class="text-[15px] font-bold">{@title}</h2>
      <span class="text-[13px] text-text-muted">{@caption}</span>
    </div>
    """
  end

  defp group_caption(%OptionGroup{options: [option]} = group, true, %Item{} = item, variant_id) do
    rule = if group.required, do: "ต้องใส่อย่างน้อย 1", else: "ไม่กด = ไม่ใส่"
    "ละ +#{delta(option, item, variant_id)} · #{rule}"
  end

  # A required multi-choice group must say so: the selection tag alone reads
  # as optional.
  defp group_caption(%OptionGroup{multi: true, required: true}, _counted, _item, _variant_id) do
    "ต้องเลือกอย่างน้อย 1 · เลือกได้หลายอย่าง"
  end

  defp group_caption(group, _counted, _item, _variant_id) do
    case OptionGroup.selection(group) do
      :required -> "ต้องเลือก 1"
      :single -> "เลือก 1 · ไม่เลือกก็ได้"
      :multi -> "เลือกได้หลายอย่าง"
    end
  end

  defp delta(option, %Item{price_variants: variants}, variant_id) do
    Option.delta(option, Enum.find_index(variants, &(&1.id == variant_id)) || 0)
  end

  # A priced choice shows the full prices (ทะเล 90/130); an add-on shows +20.
  defp option_price(option, %OptionGroup{multi: false}, %Item{} = item, _variant_id) do
    if Option.price_label(option) do
      item.price_variants
      |> Enum.with_index()
      |> Enum.map_join("/", fn {variant, index} ->
        variant.price + Option.delta(option, index)
      end)
    end
  end

  defp option_price(option, _group, item, variant_id) do
    case delta(option, item, variant_id) do
      0 -> nil
      delta -> "+#{delta}"
    end
  end
end
