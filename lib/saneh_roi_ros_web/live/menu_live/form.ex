defmodule SanehRoiRosWeb.MenuLive.Form do
  @moduledoc """
  เพิ่มเมนู / แก้ไขเมนู (1, 1b–1f) and its option-group screens (2, 2b).

  One LiveView holds the whole flow so unsaved input survives while the
  manager edits option groups. The sub-screen is chosen with the `group`
  query param (patched, so the browser back button works):

    * none — the item form
    * `group=pick` — choose an existing option group or create one
    * `group=new` / `group=<id>` — edit an option group (2 / 2b)

  Option groups are shared between items, so "เสร็จ" saves the group right
  away; the item itself (sizes, attached groups, …) is saved with
  "บันทึกเมนู".
  """
  use SanehRoiRosWeb, :live_view

  alias SanehRoiRos.Menu
  alias SanehRoiRos.Menu.{Item, Option, OptionGroup}

  @drinks "เครื่องดื่ม"
  @extras "เพิ่มเติม"
  @ice_cream "ไอศกรีม"
  @snacks "ขนมถุง"

  @impl true
  def mount(params, _session, socket) do
    categories = Menu.list_categories()

    item =
      case socket.assigns.live_action do
        :edit -> Menu.get_item!(params["id"])
        :new -> Menu.new_item(default_category_id(categories, params["category"]))
      end

    attached = Enum.map(item.item_option_groups, & &1.option_group)

    {:ok,
     socket
     |> assign(:page_title, if(item.id, do: "แก้ไขเมนู", else: "เพิ่มเมนู"))
     |> assign(:categories, categories)
     |> assign(:item, item)
     |> assign(:base_path, base_path(item))
     |> assign(:groups, Map.new(attached, &{&1.id, &1}))
     |> assign(:attached_ids, Enum.map(attached, & &1.id))
     |> assign(:preview_picks, %{variant: 0, options: %{}})
     |> assign_item_form(Menu.change_item(item))}
  end

  defp default_category_id([], _), do: nil

  defp default_category_id([first | _] = categories, id) do
    Enum.find(categories, first, &(to_string(&1.id) == id)).id
  end

  defp base_path(%Item{id: nil}), do: ~p"/menu/new"
  defp base_path(%Item{id: id}), do: ~p"/menu/#{id}/edit"

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, apply_screen(socket, params["group"])}
  end

  defp apply_screen(socket, nil), do: assign(socket, :screen, :item)

  defp apply_screen(socket, "pick") do
    attached = MapSet.new(socket.assigns.attached_ids)
    available = Enum.reject(Menu.list_option_groups(), &MapSet.member?(attached, &1.id))

    socket
    |> assign(:screen, :pick)
    |> assign(:available_groups, available)
  end

  defp apply_screen(socket, "new") do
    group = Menu.new_option_group()

    socket
    |> assign(:screen, :group)
    |> assign(:group, group)
    |> assign(:group_usage, 0)
    |> assign_group_form(
      Menu.change_option_group(group, %{"options" => %{"0" => %{"name" => ""}}})
    )
  end

  defp apply_screen(socket, id) do
    group = Menu.get_option_group!(id)

    socket
    |> assign(:screen, :group)
    |> assign(:group, group)
    |> assign(:group_usage, Menu.option_group_usage(group))
    |> assign_group_form(Menu.change_option_group(group))
  end

  defp assign_item_form(socket, changeset) do
    socket
    |> assign(:item_changeset, changeset)
    |> assign(:form, to_form(changeset, as: :item))
  end

  defp assign_group_form(socket, changeset) do
    assign(socket, :group_form, to_form(changeset, as: :group))
  end

  # ---------------------------------------------------------------- item events

  @impl true
  def handle_event("validate", %{"item" => params}, socket) do
    changeset =
      socket.assigns.item
      |> Menu.change_item(params)
      |> Map.put(:action, :validate)

    {:noreply, assign_item_form(socket, changeset)}
  end

  # The preview can be tapped like the ordering screen; nothing is saved.
  def handle_event("preview_variant", %{"index" => index}, socket) do
    picks = %{socket.assigns.preview_picks | variant: String.to_integer(index)}
    {:noreply, assign(socket, :preview_picks, picks)}
  end

  def handle_event("preview_option", %{"group" => group_id, "option" => option_id}, socket) do
    group = Map.fetch!(socket.assigns.groups, String.to_integer(group_id))
    option_id = String.to_integer(option_id)
    chosen = Map.get(socket.assigns.preview_picks.options, group.id, MapSet.new())

    chosen =
      cond do
        MapSet.member?(chosen, option_id) -> MapSet.delete(chosen, option_id)
        group.multi -> MapSet.put(chosen, option_id)
        true -> MapSet.new([option_id])
      end

    picks = put_in(socket.assigns.preview_picks, [:options, group.id], chosen)
    {:noreply, assign(socket, :preview_picks, picks)}
  end

  def handle_event("save", %{"item" => params}, socket) do
    params = Map.put(params, "option_group_ids", socket.assigns.attached_ids)

    result =
      case socket.assigns.item do
        %Item{id: nil} -> Menu.create_item(params)
        item -> Menu.update_item(item, params)
      end

    case result do
      {:ok, item} ->
        {:noreply,
         socket
         |> put_flash(:info, "บันทึก #{item.name} แล้ว")
         |> push_navigate(to: ~p"/menu?#{[category: item.category_id]}")}

      {:error, changeset} ->
        {:noreply, assign_item_form(socket, changeset)}
    end
  end

  def handle_event("attach_group", %{"id" => id}, socket) do
    group = Menu.get_option_group!(id)

    {:noreply,
     socket
     |> attach(group)
     |> push_patch(to: socket.assigns.base_path)}
  end

  # ---------------------------------------------------------------- group events

  def handle_event("validate_group", %{"group" => params}, socket) do
    params = apply_max_step(params)

    changeset =
      socket.assigns.group
      |> Menu.change_option_group(params)
      |> Map.put(:action, :validate)

    {:noreply, assign_group_form(socket, changeset)}
  end

  def handle_event("save_group", %{"group" => params}, socket) do
    case Menu.save_option_group(socket.assigns.group, params) do
      {:ok, group} ->
        {:noreply,
         socket
         |> attach(group)
         |> push_patch(to: socket.assigns.base_path)}

      {:error, changeset} ->
        {:noreply, assign_group_form(socket, changeset)}
    end
  end

  def handle_event("detach_group", _params, socket) do
    id = socket.assigns.group.id

    {:noreply,
     socket
     |> assign(:attached_ids, List.delete(socket.assigns.attached_ids, id))
     |> push_patch(to: socket.assigns.base_path)}
  end

  # The − / + of "เลือกได้สูงสุด": going below 1 means no limit.
  defp apply_max_step(%{"max_select_step" => step} = params) do
    current =
      case Integer.parse(to_string(params["max_select"])) do
        {number, _rest} -> number
        :error -> 0
      end

    next = max(current + String.to_integer(step), 0)

    params
    |> Map.delete("max_select_step")
    |> Map.put("max_select", if(next == 0, do: "", else: to_string(next)))
  end

  defp apply_max_step(params), do: params

  defp attach(socket, %OptionGroup{id: id} = group) do
    ids = socket.assigns.attached_ids

    socket
    |> assign(:groups, Map.put(socket.assigns.groups, id, group))
    |> assign(:attached_ids, if(id in ids, do: ids, else: ids ++ [id]))
  end

  # ---------------------------------------------------------------- render

  @impl true
  def render(%{screen: :pick} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} bare>
      <.scroll_top_hook />
      <UI.screen
        id="group-picker"
        padded={false}
        class={nav_offset()}
        content_class={item_column()}
        phx-hook=".ScrollTop"
      >
        <:top>
          <UI.top_bar
            title="เพิ่มตัวเลือก"
            size={:md}
            back={@base_path}
            back_patch
            class="border-b border-border-soft pb-2"
            inner_class={item_column()}
          />
        </:top>
        <div class="flex flex-col gap-2.5 pt-2">
          <div class="flex flex-col gap-0.5">
            <span class="text-[14px] font-semibold">ใช้ชุดที่มีอยู่แล้ว</span>
            <span class="text-[13px] text-text-muted">แตะเพื่อเพิ่มให้เมนูนี้ · ชุดเดียวกันใช้ได้หลายเมนู</span>
          </div>
          <div class="grid grid-cols-1 items-start gap-2.5 md:grid-cols-2 md:gap-3">
            <.option_group_row
              :for={group <- @available_groups}
              id={"pick-group-#{group.id}"}
              name={group.name}
              selection={OptionGroup.selection(group)}
              options={option_labels(group.options)}
              phx-click="attach_group"
              phx-value-id={group.id}
            />
          </div>
          <p
            :if={@available_groups == []}
            id="pick-group-empty"
            class="rounded-lg bg-sand px-3.5 py-3 text-[14px] text-note-text"
          >
            ยังไม่มีชุดตัวเลือกอื่น
          </p>
          <UI.button
            id="new-group"
            variant={:dashed}
            block
            patch={"#{@base_path}?group=new"}
            class="mt-1"
          >
            + สร้างชุดตัวเลือกใหม่
          </UI.button>
        </div>
      </UI.screen>
      <.desktop_nav role={@current_role} toast={@toast} />
    </Layouts.app>
    """
  end

  def render(%{screen: :group} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} bare>
      <.scroll_top_hook />
      <UI.screen
        id="group-editor"
        padded={false}
        class={nav_offset()}
        content_class={group_column()}
        phx-hook=".ScrollTop"
      >
        <:top>
          <UI.top_bar
            title="ตัวเลือก"
            size={:md}
            back={@base_path}
            back_patch
            class="border-b border-border-soft pb-2"
            inner_class={group_column()}
          />
        </:top>

        <.form
          for={@group_form}
          id="group-form"
          phx-change="validate_group"
          phx-submit="save_group"
          class="flex flex-col gap-[22px] pt-2 pb-4"
        >
          <UI.input
            field={@group_form[:name]}
            label={if(multi?(@group_form), do: "ชื่อชุด", else: "ชื่อตัวเลือก")}
            placeholder="เช่น เส้น, ไม่ใส่"
          />

          <div class="flex flex-col gap-2.5">
            <span class="text-[14px] font-semibold">ลูกค้าเลือกได้</span>
            <.radio_segment
              id="group-multi"
              field={@group_form[:multi]}
              options={[{"false", "1 อย่าง"}, {"true", "หลายอย่าง"}]}
            />
            <.switch_field
              id="group-required"
              plain
              field={@group_form[:required]}
              title="ต้องเลือกก่อนสั่ง"
              subtitle={multi?(@group_form) && "ปิดไว้ = ไม่เลือกเลยก็สั่งได้"}
            />
            <div :if={multi?(@group_form)} id="group-max" class="flex min-h-12 items-center gap-2">
              <span class="flex flex-1 flex-col leading-[1.3]">
                <span class="text-[15px]">เลือกได้สูงสุด</span>
                <small class="text-[13px] text-text-muted">กันพนักงานกดเกิน</small>
              </span>
              <input
                type="hidden"
                name={@group_form[:max_select].name}
                value={@group_form[:max_select].value}
              />
              <div class="flex flex-none items-center rounded-md border-[1.5px] border-border bg-surface">
                <button
                  id="group-max-minus"
                  type="button"
                  name="group[max_select_step]"
                  value="-1"
                  phx-click={JS.dispatch("change")}
                  aria-label="ลดจำนวน"
                  class="size-11 cursor-pointer rounded-md text-[20px] text-primary active:bg-primary-tint"
                >
                  −
                </button>
                <span id="group-max-value" class="min-w-[72px] text-center text-[15px] font-semibold">
                  {max_select_label(@group_form[:max_select].value)}
                </span>
                <button
                  id="group-max-plus"
                  type="button"
                  name="group[max_select_step]"
                  value="1"
                  phx-click={JS.dispatch("change")}
                  aria-label="เพิ่มจำนวน"
                  class="size-11 cursor-pointer rounded-md text-[20px] text-primary active:bg-primary-tint"
                >
                  +
                </button>
              </div>
            </div>
          </div>

          <div class="flex flex-col gap-2.5">
            <div class="flex items-baseline justify-between">
              <span class="text-[14px] font-semibold">ตัวเลือก</span>
              <span class="text-[13px] text-text-muted">บวกราคา (บาท)</span>
            </div>
            <div class="overflow-hidden rounded-xl border-[1.5px] border-border-soft bg-surface">
              <div id="group-options" class="[&>*]:border-b [&>*]:border-divider">
                <.inputs_for :let={of} field={@group_form[:options]}>
                  <div id={"option-row-#{of.index}"} class="flex items-start gap-2.5 py-2 pr-2 pl-3">
                    <input type="hidden" name="group[options_sort][]" value={of.index} />
                    <.row_input
                      field={of[:name]}
                      aria-label="ชื่อตัวเลือก"
                      placeholder="พิมพ์ชื่อตัวเลือก…"
                      class="flex-1"
                      phx-mounted={of.index > 0 && new_blank_row?(of) && JS.focus()}
                    />
                    <.row_input
                      field={of[:price_text]}
                      value={price_text_value(of)}
                      aria-label={"บวกราคา #{of[:name].value}"}
                      inputmode="decimal"
                      placeholder="0"
                      class="w-[88px] text-right"
                      input_class="text-right font-semibold"
                    />
                    <button
                      id={"option-row-#{of.index}-drop"}
                      type="button"
                      name="group[options_drop][]"
                      value={of.index}
                      phx-click={JS.dispatch("change")}
                      aria-label={"ลบ #{of[:name].value}"}
                      class="flex size-11 flex-none cursor-pointer items-center justify-center rounded-sm text-icon-muted transition-colors hover:bg-surface-white hover:text-danger"
                    >
                      <.icon name="hero-x-mark" class="size-[18px]" />
                    </button>
                  </div>
                </.inputs_for>
              </div>
              <input type="hidden" name="group[options_drop][]" />
              <button
                id="add-option"
                type="button"
                name="group[options_sort][]"
                value="new"
                phx-click={JS.dispatch("change")}
                class="h-12 w-full cursor-pointer px-4 text-left text-[15px] font-semibold text-primary transition-colors hover:bg-surface-white"
              >
                + เพิ่มตัวเลือก
              </button>
            </div>
            <p
              :for={msg <- errors(@group_form[:options])}
              class="text-[13px] font-semibold text-danger"
            >
              {msg}
            </p>
            <p class="text-[13px] leading-normal text-text-muted">
              ราคาต่างกันตามขนาด ใส่คั่นด้วย / ตามลำดับขนาด เช่น ทะเล 40 / 70
            </p>
          </div>

          <UI.hint :if={@group_usage > 1} id="group-shared-hint">
            ชุดนี้ใช้ร่วมกับเมนูอื่น ({@group_usage} เมนู) ถ้าแก้ตรงนี้ ทุกเมนูที่ใช้ชุดนี้จะเปลี่ยนตามด้วย
          </UI.hint>
        </.form>

        <:bottom>
          <UI.footer_bar inner_class={group_column()}>
            <div class="flex gap-2.5 md:justify-end">
              <UI.button
                :if={@group.id && @group.id in @attached_ids}
                id="detach-group"
                variant={:danger}
                phx-click="detach_group"
                class="flex-none border-0! bg-transparent! px-3.5 text-[15px] whitespace-nowrap"
              >
                เอาออกจากเมนูนี้
              </UI.button>
              <UI.button
                id="save-group"
                type="submit"
                form="group-form"
                variant={:primary}
                phx-disable-with="กำลังบันทึก…"
                class="flex-1 md:w-44 md:flex-none"
              >
                เสร็จ
              </UI.button>
            </div>
          </UI.footer_bar>
        </:bottom>
      </UI.screen>
      <.desktop_nav role={@current_role} toast={@toast} />
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :preview, build_preview(assigns))

    ~H"""
    <Layouts.app flash={@flash} bare>
      <.scroll_top_hook />
      <UI.screen
        id="menu-form"
        padded={false}
        class={nav_offset()}
        content_class={item_column()}
      >
        <:top>
          <UI.top_bar
            title={@page_title}
            size={:md}
            back={~p"/menu?#{back_query(@form)}"}
            class="border-b border-border-soft pb-2"
            inner_class={item_column()}
          />
        </:top>

        <.form
          for={@form}
          id="item-form"
          phx-change="validate"
          phx-submit="save"
          class="grid grid-cols-1 gap-7 pt-3 pb-4 lg:grid-cols-[minmax(0,1fr)_360px] lg:items-start lg:gap-10 lg:pt-5"
        >
          <div class="flex min-w-0 flex-col gap-7">
            <UI.input
              field={@form[:category_id]}
              type="select"
              label="หมวด"
              hint={category_hint(category_name(@form, @categories))}
              options={Enum.map(@categories, &{&1.name, &1.id})}
            />

            <div :if={drinks?(@form, @categories)} class="flex flex-col gap-1.5">
              <span class="text-[14px] font-semibold">กลุ่ม</span>
              <.radio_chips
                id="item-drink-group"
                field={@form[:drink_group]}
                options={Item.drink_groups()}
              />
              <small class="text-[13px] text-text-muted">กลุ่มบอกว่าเมนูไปอยู่ส่วนไหนในแท็บเครื่องดื่ม</small>
            </div>

            <div class="grid grid-cols-1 items-start gap-7 md:grid-cols-2 md:gap-4">
              <UI.input
                field={@form[:name]}
                label="ชื่อเมนู"
                placeholder="เช่น น้ำตก"
              />

              <UI.input
                field={@form[:short_names]}
                label="ชื่อย่อ (ใช้ค้นหาตอนรับออเดอร์)"
                hint="คั่นด้วยจุลภาค · ไม่บังคับ"
                class="[&_input]:font-normal [&_input]:text-[16px]"
              />
            </div>

            <div class="flex flex-col gap-2.5">
              <div class="flex items-baseline justify-between">
                <span class="text-[14px] font-semibold">{size_title(category_name(@form, @categories))}</span>
                <span class="text-[13px] text-text-muted">ชื่อขนาด · ราคา (บาท)</span>
              </div>
              <div class="overflow-hidden rounded-xl border-[1.5px] border-border-soft bg-surface">
                <div id="item-variants" class="[&>*]:border-b [&>*]:border-divider">
                  <.inputs_for :let={vf} field={@form[:price_variants]}>
                    <div
                      id={"variant-row-#{vf.index}"}
                      class="flex items-start gap-2.5 py-2 pr-2 pl-3"
                    >
                      <input type="hidden" name="item[variants_sort][]" value={vf.index} />
                      <.row_input
                        field={vf[:name]}
                        aria-label="ชื่อขนาด"
                        placeholder="เช่น ธรรมดา"
                        class="flex-1"
                        phx-mounted={vf.index > 0 && new_blank_row?(vf) && JS.focus()}
                      />
                      <.row_input
                        field={vf[:price]}
                        type="number"
                        aria-label={"ราคา #{vf[:name].value}"}
                        inputmode="numeric"
                        min="0"
                        placeholder="0"
                        class="w-[88px]"
                        input_class="text-right text-[17px] font-semibold border-border"
                      />
                      <button
                        :if={vf.index > 0}
                        id={"variant-row-#{vf.index}-drop"}
                        type="button"
                        name="item[variants_drop][]"
                        value={vf.index}
                        phx-click={JS.dispatch("change")}
                        aria-label={"ลบขนาด #{vf[:name].value}"}
                        class="flex size-11 flex-none cursor-pointer items-center justify-center rounded-sm text-icon-muted transition-colors hover:bg-surface-white hover:text-danger"
                      >
                        <.icon name="hero-x-mark" class="size-[18px]" />
                      </button>
                      <span :if={vf.index == 0} class="w-11 flex-none" />
                    </div>
                  </.inputs_for>
                </div>
                <input type="hidden" name="item[variants_drop][]" />
                <button
                  id="add-variant"
                  type="button"
                  name="item[variants_sort][]"
                  value="new"
                  phx-click={JS.dispatch("change")}
                  class="h-12 w-full cursor-pointer px-4 text-left text-[15px] font-semibold text-primary transition-colors hover:bg-surface-white"
                >
                  {add_size_label(category_name(@form, @categories))}
                </button>
              </div>
              <p
                :for={msg <- errors(@form[:price_variants])}
                class="text-[13px] font-semibold text-danger"
              >
                {msg}
              </p>
              <p
                :if={size_hint(category_name(@form, @categories), brewed?(@form))}
                id="item-size-hint"
                class="text-[13px] leading-normal text-text-muted"
              >
                {size_hint(category_name(@form, @categories), brewed?(@form))}
              </p>
            </div>

            <div class="flex flex-col gap-2.5">
              <div class="flex flex-col gap-0.5">
                <span class="text-[14px] font-semibold">ตัวเลือกตอนสั่ง</span>
                <span class="text-[13px] text-text-muted">สิ่งที่พนักงานต้องถามลูกค้า แตะเพื่อแก้</span>
              </div>
              <UI.hint :if={brewed?(@form) and @attached_ids == []} id="item-brewed-hint">
                น้ำชงไม่มีตัวเลือก · ชงสูตรเดียว · หน้ารับออเดอร์แตะขนาดแล้วเพิ่มเลย
              </UI.hint>
              <div id="item-groups" class="flex flex-col gap-2.5">
                <.option_group_row
                  :for={group <- attached_groups(assigns)}
                  id={"item-group-#{group.id}"}
                  name={group.name}
                  selection={OptionGroup.selection(group)}
                  options={option_labels(group.options)}
                  patch={"#{@base_path}?group=#{group.id}"}
                />
              </div>
              <.link
                :if={@attached_ids == [] and not brewed?(@form)}
                id="add-group"
                patch={"#{@base_path}?group=pick"}
                class="rounded-lg border-[1.5px] border-dashed border-border-dashed bg-surface p-3.5 text-center text-[14px] text-text-muted transition-colors hover:bg-surface-white"
              >
                ไม่มี · <span class="font-semibold text-primary underline">+ เพิ่มตัวเลือก</span>
              </.link>
              <UI.button
                :if={@attached_ids != [] or brewed?(@form)}
                id="add-group"
                variant={:dashed}
                block
                patch={"#{@base_path}?group=pick"}
              >
                + เพิ่มตัวเลือก
              </UI.button>
            </div>

            <.switch_field
              id="item-print"
              field={@form[:print_to_kitchen]}
              title="พิมพ์ลงใบครัว"
              subtitle={
                print_hint(checked?(@form[:print_to_kitchen]), category_name(@form, @categories))
              }
            />
          </div>

          <aside class="min-w-0 lg:sticky lg:top-5">
            <.preview preview={@preview} />
          </aside>
        </.form>

        <:bottom>
          <UI.footer_bar inner_class={item_column()}>
            <div class="flex gap-2.5 md:justify-end">
              <UI.button id="cancel-item" navigate={~p"/menu?#{back_query(@form)}"} class="px-[18px]">
                ยกเลิก
              </UI.button>
              <UI.button
                id="save-item"
                type="submit"
                form="item-form"
                variant={:primary}
                phx-disable-with="กำลังบันทึก…"
                class="flex-1 md:w-44 md:flex-none"
              >
                บันทึกเมนู
              </UI.button>
            </div>
          </UI.footer_bar>
        </:bottom>
      </UI.screen>
      <.desktop_nav role={@current_role} toast={@toast} />
    </Layouts.app>
    """
  end

  # ---------------------------------------------------------------- form pieces

  # Page widths on larger screens. The item form has two columns; an option
  # group is one short list, so it stays narrower.
  defp item_column, do: "mx-auto w-full max-w-6xl"
  defp group_column, do: "mx-auto w-full max-w-2xl"
  defp nav_offset, do: "md:pl-24 lg:pl-56"

  attr :role, :atom, required: true
  attr :toast, :map, default: nil

  # Phones give these focused screens the full height, with no bottom bar.
  defp desktop_nav(assigns) do
    ~H"""
    <.main_nav current={:menu} role={@role} class="max-md:hidden" />
    <.app_toast toast={@toast} />
    """
  end

  # The option-group screens start at the top of the page instead of keeping
  # the item form's scroll position. (Returning to the item form keeps the
  # browser's position, so the manager lands back near the option groups.)
  defp scroll_top_hook(assigns) do
    ~H"""
    <script :type={Phoenix.LiveView.ColocatedHook} name=".ScrollTop">
      export default {
        mounted() { window.scrollTo(0, 0) }
      }
    </script>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :type, :string, default: "text"
  attr :value, :any, default: nil
  attr :class, :any, default: nil
  attr :input_class, :any, default: nil
  attr :rest, :global, include: ~w(placeholder inputmode min phx-mounted)

  # Compact 44px input used inside the size / option rows, with its error below.
  defp row_input(assigns) do
    errors = if used_input?(assigns.field), do: errors(assigns.field), else: []
    assigns = assign(assigns, :errors, errors)

    ~H"""
    <ui-field
      id={"#{@field.id}-field"}
      invalid={@errors != [] && "true"}
      class={["flex min-w-0 flex-col gap-1", @class]}
    >
      <ui-input class="contents">
        <input
          type={@type}
          id={@field.id}
          name={@field.name}
          value={@value || Phoenix.HTML.Form.normalize_value(@type, @field.value)}
          aria-invalid={@errors != [] && "true"}
          class={[
            "h-11 w-full min-w-0 rounded-sm border-[1.5px] bg-surface-white px-3 text-[16px] text-primary outline-none",
            "transition-colors duration-150 placeholder:font-normal placeholder:text-icon-muted",
            "focus:border-2 focus:border-primary focus:px-[11.5px]",
            if(@errors == [], do: "border-border-soft", else: "border-danger"),
            @input_class
          ]}
          {@rest}
        />
      </ui-input>
      <ui-field-error
        :if={@errors != []}
        match="true"
        id={"#{@field.id}-error"}
        class="flex flex-col text-[12px] font-semibold text-danger"
      >
        <span :for={msg <- @errors}>{msg}</span>
      </ui-field-error>
    </ui-field>
    """
  end

  attr :id, :string, required: true
  attr :field, Phoenix.HTML.FormField, required: true
  attr :title, :string, required: true
  attr :subtitle, :any, default: nil
  attr :plain, :boolean, default: false, doc: "a plain row instead of a card"

  # A ui-switch that belongs to the form: it changes on its own, and the
  # hidden input it keeps in step (assets/js/ui_sdk.js) is what submits. It's
  # a text input with `hidden`, not type="hidden", so form/3 in tests can set it.
  defp switch_field(assigns) do
    assigns = assign(assigns, :checked, checked?(assigns.field))

    ~H"""
    <label
      id={"#{@id}-label"}
      for={@id}
      class={[
        "flex cursor-pointer items-center gap-3",
        if(@plain,
          do: "min-h-12",
          else: "rounded-xl border-[1.5px] border-border-soft bg-surface py-3 pr-3 pl-4"
        )
      ]}
    >
      <span class="flex flex-1 flex-col gap-0.5">
        <span class={if(@plain, do: "text-[15px]", else: "text-[16px] font-bold")}>{@title}</span>
        <small :if={@subtitle} class="text-[13px] text-text-muted">{@subtitle}</small>
      </span>
      <input type="text" hidden id={"#{@id}-input"} name={@field.name} value={to_string(@checked)} />
      <ui-switch
        id={@id}
        data-input={"#{@id}-input"}
        checked={@checked}
        data-checked={@checked}
        role="switch"
        aria-checked={to_string(@checked)}
        class="group flex-none rounded-full outline-none"
      >
        <span class={[
          "flex h-[30px] w-[52px] items-center rounded-full bg-switch-off p-[3px] transition-colors duration-200",
          "group-focus-visible:outline-2 group-focus-visible:outline-offset-2 group-focus-visible:outline-primary",
          "group-data-checked:bg-primary"
        ]}>
          <ui-switch-thumb
            data-checked={@checked}
            class={[
              "block size-6 rounded-full bg-surface-white shadow-sm transition-transform duration-200",
              "data-checked:translate-x-[22px]"
            ]}
          >
          </ui-switch-thumb>
        </span>
      </ui-switch>
    </label>
    """
  end

  attr :id, :string, required: true
  attr :field, Phoenix.HTML.FormField, required: true
  attr :options, :list, required: true

  # Segment-styled radio group (2 / 2b: "1 อย่าง | หลายอย่าง").
  defp radio_segment(assigns) do
    assigns = assign(assigns, :value, to_string(assigns.field.value))

    ~H"""
    <input type="text" hidden id={"#{@id}-input"} name={@field.name} value={@value} />
    <ui-radio-group
      id={@id}
      data-input={"#{@id}-input"}
      value={@value}
      class="grid auto-cols-fr grid-flow-col gap-1 rounded-lg bg-sand p-1"
    >
      <label
        :for={{value, label} <- @options}
        id={"#{@id}-#{value}-label"}
        class={[
          "flex h-11 cursor-pointer items-center justify-center rounded-sm text-[15px] text-text-muted",
          "transition-colors duration-150 hover:text-primary",
          "has-focus-visible:outline-2 has-focus-visible:outline-primary",
          "has-[[data-checked]]:bg-surface-white has-[[data-checked]]:font-bold has-[[data-checked]]:text-primary"
        ]}
      >
        <ui-radio
          id={"#{@id}-#{value}"}
          value={value}
          data-checked={@value == value}
          class="sr-only"
        >
        </ui-radio>
        {label}
      </label>
    </ui-radio-group>
    """
  end

  attr :id, :string, required: true
  attr :field, Phoenix.HTML.FormField, required: true
  attr :options, :list, required: true

  # Chip-styled radio group (drink group: น้ำชง / น้ำอัดลม / น้ำเปล่า).
  defp radio_chips(assigns) do
    ~H"""
    <input type="text" hidden id={"#{@id}-input"} name={@field.name} value={@field.value} />
    <ui-radio-group
      id={@id}
      data-input={"#{@id}-input"}
      value={@field.value}
      class="grid grid-cols-3 gap-2"
    >
      <label
        :for={{option, index} <- Enum.with_index(@options)}
        id={"#{@id}-#{index}-label"}
        class={[
          "flex h-11 cursor-pointer items-center justify-center rounded-md border-[1.5px] border-border",
          "bg-surface text-[15px] text-primary transition-colors duration-150 hover:bg-surface-white",
          "has-focus-visible:outline-2 has-focus-visible:outline-primary",
          "has-[[data-checked]]:border-primary has-[[data-checked]]:bg-primary",
          "has-[[data-checked]]:font-semibold has-[[data-checked]]:text-on-primary"
        ]}
      >
        <ui-radio
          id={"#{@id}-#{index}"}
          value={option}
          data-checked={@field.value == option}
          class="sr-only"
        >
        </ui-radio>
        {option}
      </label>
    </ui-radio-group>
    """
  end

  # ---------------------------------------------------------------- preview

  attr :preview, :map, required: true

  # "ตัวอย่าง (หน้ารับออเดอร์)": roughly how the item looks when ordering.
  defp preview(%{preview: %{style: :price_buttons}} = assigns) do
    ~H"""
    <div id="item-preview" class="flex flex-col gap-2.5">
      <span class="text-[14px] font-semibold">ตัวอย่าง (หน้ารับออเดอร์)</span>
      <div class="flex items-center gap-2 rounded-xl border-[1.5px] border-border-soft bg-surface-white p-3.5">
        <span class="min-w-0 flex-1 text-[15px] font-semibold">{@preview.name}</span>
        <button
          :for={{v, i} <- Enum.with_index(@preview.variants)}
          id={"item-preview-variant-#{i}"}
          type="button"
          phx-click="preview_variant"
          phx-value-index={i}
          aria-pressed={to_string(i == @preview.variant)}
          class={[
            "flex h-11 min-w-16 flex-none cursor-pointer flex-col items-center justify-center rounded-md border-[1.5px] px-2 leading-tight transition active:scale-95",
            if(i == @preview.variant,
              do: "border-primary bg-primary text-on-primary",
              else: "border-border bg-surface"
            )
          ]}
        >
          <small
            :if={v.name != to_string(v.price)}
            class={[
              "text-[11px]",
              if(i == @preview.variant, do: "text-on-primary", else: "text-text-muted")
            ]}
          >
            {v.name}
          </small>
          <b class="text-[17px]">{v.price}</b>
        </button>
      </div>
      <p class="text-[13px] leading-normal text-text-muted">
        มีหลายขนาดแต่ไม่มีตัวเลือก จะแสดงเป็นปุ่มราคาแบบนี้เอง แตะทีเดียวก็เพิ่ม
      </p>
    </div>
    """
  end

  defp preview(assigns) do
    ~H"""
    <div id="item-preview" class="flex flex-col gap-2.5">
      <span class="text-[14px] font-semibold">ตัวอย่าง (หน้ารับออเดอร์)</span>
      <div class="flex flex-col gap-3.5 rounded-xl border-[1.5px] border-border-soft bg-surface-white p-4">
        <span class="text-[18px] font-bold">{@preview.name}</span>
        <.preview_group
          :if={length(@preview.variants) > 1}
          label="ขนาด"
          chips={
            for {v, i} <- Enum.with_index(@preview.variants) do
              %{
                id: "item-preview-variant-#{i}",
                text: variant_chip(v, @preview.variants),
                selected: i == @preview.variant,
                click: "preview_variant",
                values: %{"phx-value-index" => i}
              }
            end
          }
        />
        <.preview_group
          :for={group <- @preview.groups}
          label={if(group.multi, do: "#{group.name} · เลือกได้หลายอย่าง", else: group.name)}
          chips={
            for o <- group.options do
              %{
                id: "item-preview-option-#{group.id}-#{o.id}",
                text: option_chip(o),
                selected: MapSet.member?(Map.get(@preview.chosen, group.id, MapSet.new()), o.id),
                click: "preview_option",
                values: %{"phx-value-group" => group.id, "phx-value-option" => o.id}
              }
            end
          }
        />
        <div class="flex items-baseline justify-between border-t border-dashed border-border pt-3">
          <span class="text-[15px] text-text-muted">ราคา</span>
          <span id="item-preview-price" class="text-[32px] leading-[1.1] font-bold">
            {@preview.price} <span class="text-[16px] font-semibold">บาท</span>
          </span>
        </div>
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :chips, :list, required: true

  defp preview_group(assigns) do
    ~H"""
    <div class="flex flex-col gap-1.5">
      <span class="text-[13px] text-text-muted">{@label}</span>
      <div class="flex flex-wrap gap-1.5">
        <button
          :for={chip <- @chips}
          id={chip.id}
          type="button"
          phx-click={chip.click}
          aria-pressed={to_string(chip.selected)}
          class={[
            "cursor-pointer rounded-full border px-3 py-1.5 text-[14px] transition active:scale-95",
            if(chip.selected,
              do: "border-primary bg-primary text-on-primary",
              else: "border-border bg-surface-white hover:border-primary"
            )
          ]}
          {chip.values}
        >
          {chip.text}
        </button>
      </div>
    </div>
    """
  end

  defp build_preview(assigns) do
    changeset = assigns.item_changeset
    item = Ecto.Changeset.apply_changes(changeset)

    # A negative price being typed is an error on the field; preview it as 0.
    variants =
      item.price_variants
      |> Enum.map(&%{name: blank_to(&1.name, "–"), price: max(&1.price || 0, 0)})

    groups = attached_groups(assigns)
    picks = assigns.preview_picks
    # Sizes can be removed while the preview has one picked.
    variant = min(picks.variant, max(length(variants) - 1, 0))
    chosen = picks.options

    extras =
      for group <- groups,
          option <- group.options,
          MapSet.member?(Map.get(chosen, group.id, MapSet.new()), option.id),
          reduce: 0 do
        sum -> sum + Option.delta(option, variant)
      end

    %{
      style: if(groups == [] and length(variants) > 1, do: :price_buttons, else: :full),
      name: blank_to(item.name, "ชื่อเมนู"),
      variants: variants,
      variant: variant,
      groups: groups,
      chosen: chosen,
      price: (Enum.at(variants, variant) || %{price: 0}).price + extras
    }
  end

  defp variant_chip(%{name: name, price: price}, [first | _]) do
    diff = price - first.price

    cond do
      diff > 0 -> "#{name} +#{diff}"
      diff < 0 -> "#{name} #{diff}"
      true -> name
    end
  end

  defp option_chip(option) do
    case Option.price_label(option) do
      nil -> option.name
      label -> "#{option.name} #{label}"
    end
  end

  # ---------------------------------------------------------------- helpers

  defp attached_groups(assigns) do
    Enum.map(assigns.attached_ids, &Map.fetch!(assigns.groups, &1))
  end

  defp option_labels(options) do
    Enum.map(options, fn option ->
      case Option.price_label(option) do
        nil -> option.name
        label -> "#{option.name} (#{label})"
      end
    end)
  end

  defp drinks?(form, categories) do
    id = to_string(form[:category_id].value)
    Enum.any?(categories, &(to_string(&1.id) == id and &1.name == @drinks))
  end

  defp category_name(form, categories) do
    id = to_string(form[:category_id].value)
    Enum.find_value(categories, &(to_string(&1.id) == id && &1.name))
  end

  defp brewed?(form), do: form[:drink_group].value == "น้ำชง"

  defp category_hint(@extras), do: "หมวดเพิ่มเติมไม่มีชุดตัวเลือกตั้งต้น"
  defp category_hint(_name), do: nil

  defp size_title(@ice_cream), do: "ราคาคิดตามจำนวนลูก"
  defp size_title(_name), do: "ขนาดและราคา"

  defp add_size_label(@ice_cream), do: "+ เพิ่มราคาแบบอื่น"
  defp add_size_label(_name), do: "+ เพิ่มขนาด"

  defp size_hint(@extras, _brewed?), do: "ชื่อขนาดจะเป็นราคาก็ได้ หรือเป็น เล็ก/กลาง/ใหญ่ ก็ได้"
  defp size_hint(@snacks, _brewed?), do: "มีราคาเดียวก็ลบแถวที่ 2 ออก"
  defp size_hint(@ice_cream, _brewed?), do: "ถ้วยละกี่ลูกก็ได้ · 3 ลูก = 30 บาท"
  defp size_hint(@drinks, true), do: "น้ำอัดลมใช้ขนาดเป็น กระป๋อง / ขวดแก้ว / แก้วใหญ่ แทน"
  defp size_hint(_name, _brewed?), do: nil

  defp print_hint(true, @drinks), do: "ปิดได้ถ้าพนักงานหน้าร้านชงเอง"
  defp print_hint(true, _name), do: "ปิดได้ถ้าพนักงานหน้าร้านหยิบหรือชงเอง"
  defp print_hint(false, @snacks), do: "ปิดไว้ หยิบจากชั้นหน้าร้าน"
  defp print_hint(false, @ice_cream), do: "ปิดไว้ ตักที่ตู้หน้าร้าน"
  defp print_hint(false, _name), do: "ปิดไว้ · ไม่ขึ้นใบครัว แต่ยังขึ้นบิลและใบเสร็จ"

  defp max_select_label(value) when value in [nil, ""], do: "ไม่จำกัด"
  defp max_select_label(value), do: to_string(value)

  defp multi?(form), do: checked?(form[:multi])

  defp checked?(%Phoenix.HTML.FormField{value: value}),
    do: Phoenix.HTML.Form.normalize_value("checkbox", value)

  defp back_query(form) do
    case form[:category_id].value do
      nil -> []
      "" -> []
      id -> [category: id]
    end
  end

  defp price_text_value(of) do
    case of[:price_text].value do
      nil -> Option.format_deltas(of[:price_deltas].value || [0])
      text -> text
    end
  end

  # A row the user just added (not saved, still empty) gets the focus.
  # (`phx-mounted` only runs when the row first appears, so later renders of
  # a still-empty row do not steal the focus.)
  defp new_blank_row?(f) do
    f.data.id == nil and f[:name].value in [nil, ""]
  end

  defp blank_to(nil, default), do: default
  defp blank_to("", default), do: default
  defp blank_to(value, _default), do: value

  defp errors(%Phoenix.HTML.FormField{errors: errors}) do
    Enum.map(errors, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", fn _ -> to_string(value) end)
      end)
    end)
  end
end
