defmodule SanehRoiRosUI.Form do
  @moduledoc """
  Text input / select field: 48px, radius 12, 1.5px border, label 14/600
  above and hint 13 muted below. Focus = 2px primary border on white.

  Built from ui-sdk's `<ui-field>` with `<ui-input>`, or `<ui-select>` for
  `type="select"`. A select submits through a hidden native input kept in
  step with it (assets/js/ui_sdk.js), outside the field so the field labels
  the select's trigger.

  Works with `Phoenix.HTML.FormField` (`field={@form[:name]}`) or with plain
  `name` / `value`.
  """
  use Phoenix.Component

  import SanehRoiRosUI.Icon

  @doc ~S"""
  Renders a labelled input.

      <UI.input field={@form[:customer]} label="ชื่อลูกค้า (เรียกตอนของเสร็จ)" hint="ไม่บังคับ" />
      <UI.input type="select" field={@form[:role]} label="ตำแหน่ง" options={[{"พนักงาน", "staff"}]} />
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :hint, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(text tel number password search email url select)

  attr :field, Phoenix.HTML.FormField, doc: "a form field struct, e.g. `@form[:name]`"
  attr :errors, :list, default: []
  attr :options, :list, default: [], doc: "options for `type=\"select\"`"
  attr :prompt, :string, default: nil, doc: "prompt for `type=\"select\"`"
  attr :class, :any, default: nil, doc: "extra classes for the wrapper"

  attr :rest, :global,
    include: ~w(autocomplete disabled form inputmode maxlength minlength pattern
                placeholder readonly required step min max phx-debounce)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    errors = if Phoenix.Component.used_input?(field), do: field.errors, else: []

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error/1))
    |> assign_new(:name, fn -> field.name end)
    |> assign_new(:value, fn -> field.value end)
    |> input()
  end

  def input(assigns) do
    assigns =
      assigns
      |> assign_new(:name, fn -> nil end)
      |> assign_new(:value, fn -> nil end)
      |> assign(:input_class, [
        "h-12 w-full rounded-md border-[1.5px] bg-surface px-3.5 text-[17px] font-semibold text-primary",
        "outline-none transition-colors duration-150 placeholder:font-normal placeholder:text-icon-muted",
        "focus:border-2 focus:border-primary focus:bg-surface-white focus:px-[13.5px]",
        if(assigns.errors == [], do: "border-border", else: "border-danger")
      ])

    ~H"""
    <ui-field
      id={"#{@id}-field"}
      invalid={@errors != [] && "true"}
      class={["flex flex-col gap-1.5", @class]}
    >
      <ui-field-label :if={@label} id={"#{@id}-label"} class="text-[14px] font-semibold">
        {@label}
      </ui-field-label>
      <ui-select
        :if={@type == "select"}
        id={"#{@id}-select"}
        value={@value}
        placeholder={@prompt}
        data-input={"#{@id}-input"}
        disabled={@rest[:disabled]}
        presentation="auto"
      >
        <ui-select-trigger class="contents">
          <button
            type="button"
            id={@id}
            class={[@input_class, "flex cursor-pointer items-center gap-2 text-left"]}
            aria-invalid={@errors != [] && "true"}
            {@rest}
          >
            <ui-select-value class="flex-1 truncate data-placeholder:font-normal data-placeholder:text-icon-muted">
              {selected_label(@options, @value) || @prompt}
            </ui-select-value>
            <.icon name="hero-chevron-down" class="size-5 flex-none text-icon-muted" />
          </button>
        </ui-select-trigger>
        <ui-select-content
          side-offset="6"
          class={[
            "m-0 w-(--anchor-width) max-h-(--available-height) overflow-y-auto rounded-md border-[1.5px]",
            "border-border-soft bg-surface-white p-1 text-primary shadow-header",
            "data-[presentation=sheet]:w-full data-[presentation=sheet]:rounded-t-2xl data-[presentation=sheet]:rounded-b-none",
            "data-[presentation=sheet]:px-3 data-[presentation=sheet]:pt-3 data-[presentation=sheet]:pb-[max(24px,env(safe-area-inset-bottom))]"
          ]}
        >
          <ui-select-item
            :for={{label, value} <- normalize_options(@options)}
            value={value}
            class={[
              "flex min-h-11 cursor-pointer items-center rounded-sm px-3 text-[16px] outline-none",
              "data-highlighted:bg-primary-tint data-selected:font-bold"
            ]}
          >
            {label}
          </ui-select-item>
        </ui-select-content>
      </ui-select>
      <ui-input :if={@type != "select"} class="contents">
        <input
          type={@type}
          id={@id}
          name={@name}
          value={Phoenix.HTML.Form.normalize_value(@type, @value)}
          class={@input_class}
          aria-invalid={@errors != [] && "true"}
          {@rest}
        />
      </ui-input>
      <ui-field-description
        :if={@hint && @errors == []}
        id={"#{@id}-hint"}
        class="text-[13px] text-text-muted"
      >
        {@hint}
      </ui-field-description>
      <ui-field-error
        :if={@errors != []}
        match="true"
        id={"#{@id}-error"}
        class="flex flex-col text-[13px] font-semibold text-danger"
      >
        <span :for={msg <- @errors}>{msg}</span>
      </ui-field-error>
    </ui-field>
    <input :if={@type == "select"} type="text" hidden id={"#{@id}-input"} name={@name} value={@value} />
    """
  end

  defp normalize_options(options) do
    Enum.map(options, fn
      {label, value} -> {label, to_string(value)}
      value -> {to_string(value), to_string(value)}
    end)
  end

  defp selected_label(options, value) do
    Enum.find_value(normalize_options(options), fn {label, v} ->
      v == to_string(value) && label
    end)
  end

  defp translate_error({msg, opts}) do
    Enum.reduce(opts, msg, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", fn _ -> to_string(value) end)
    end)
  end

  defp translate_error(msg) when is_binary(msg), do: msg
end
