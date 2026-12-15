import "@ui-sdk/web/button"
import "@ui-sdk/web/field"
import "@ui-sdk/web/input"
import "@ui-sdk/web/radio"
import "@ui-sdk/web/segmented-control"
import "@ui-sdk/web/select"
import "@ui-sdk/web/switch"
import "@ui-sdk/web/textarea"
import "@ui-sdk/web/toast"
import "@ui-sdk/web/toggle"

// ui-sdk writes data-*, aria-*, role, tabindex and, on popups, hidden,
// popover and style onto its elements in the browser, and LiveView's patch
// would strip them. Keep an attribute the new markup lacks only if the server
// has never rendered it on that element: one the server drops (aria-invalid
// once an error clears) must go. A <label> around a control needs a
// server-rendered id: ui-sdk would otherwise give it one the patch removes.
const KEPT = /^(data-|aria-|role$|tabindex$|type$|hidden$|popover$|style$|inert$)/
const rendered = new WeakMap()

export function keepUiAttributes(from, to) {
  if (from.nodeType !== Node.ELEMENT_NODE || !from.hasAttribute("data-slot")) return
  const names = rendered.get(from) ?? new Set()
  for (const name of to.getAttributeNames()) names.add(name)
  rendered.set(from, names)
  for (const {name, value} of from.attributes) {
    if (KEPT.test(name) && !names.has(name)) to.setAttribute(name, value)
  }
}

const CHANGES = ["checkedchange", "pressedchange", "valuechange"]

const formValue = value => (Array.isArray(value) ? value.join(",") : String(value ?? ""))

// An element marked data-controlled shows what the server rendered: cancel
// its own change. The tap reaches the LiveView as a phx-click on the native
// button inside, or through the UiChange hook below.
//
// A form control names, in data-input, a hidden native input the server
// renders with its value. Keep that input in step and fire `input` from it,
// so phx-change, form recovery and LiveViewTest all see a native field.
export function listenForUiChanges(root = document) {
  for (const type of CHANGES) {
    root.addEventListener(
      type,
      e => {
        const el = e.target
        if (!(el instanceof Element)) return
        if (el.hasAttribute("data-controlled")) {
          e.preventDefault()
          return
        }
        const input = el.dataset.input && document.getElementById(el.dataset.input)
        if (!input) return
        queueMicrotask(() => {
          if (e.defaultPrevented) return
          input.value = formValue(e.detail.value)
          input.dispatchEvent(new Event("input", {bubbles: true}))
        })
      },
      {capture: true}
    )
  }
}

const phxValues = el =>
  Object.fromEntries(
    [...el.attributes]
      .filter(a => a.name.startsWith("phx-value-"))
      .map(a => [a.name.slice("phx-value-".length), a.value])
  )

// Pushes a data-controlled element's requested change to the LiveView, for
// elements with no native button to carry a phx-click:
//
//   <ui-switch id="x" data-controlled phx-hook="UiChange"
//              data-change="checkedchange" data-event="toggle" phx-value-id="3">
export const UiChange = {
  mounted() {
    this.type = this.el.dataset.change
    this.onChange = e => {
      if (e.target !== this.el) return
      const target = this.el.getAttribute("phx-target")
      const payload = {...phxValues(this.el), value: e.detail.value}
      if (target) this.pushEventTo(target, this.el.dataset.event, payload)
      else this.pushEvent(this.el.dataset.event, payload)
    }
    this.el.addEventListener(this.type, this.onChange)
  },
  destroyed() {
    this.el.removeEventListener(this.type, this.onChange)
  },
}
