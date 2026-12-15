import "@ui-sdk/web/switch"

// ui-sdk writes data-*, aria-*, role and tabindex onto its elements in the
// browser. The server never renders most of them, so LiveView's patch would
// strip them; keep any the new markup doesn't set. The element re-derives
// them when its controlling attribute (checked, value…) changes.
const KEPT = /^(data-|aria-|role$|tabindex$)/

export function keepUiAttributes(from, to) {
  if (from.nodeType !== Node.ELEMENT_NODE || !from.hasAttribute("data-slot")) return
  for (const {name, value} of from.attributes) {
    if (KEPT.test(name) && !to.hasAttribute(name)) to.setAttribute(name, value)
  }
}

const phxValues = el =>
  Object.fromEntries(
    [...el.attributes]
      .filter(a => a.name.startsWith("phx-value-"))
      .map(a => [a.name.slice("phx-value-".length), a.value])
  )

// The server owns the state: cancel the element's own change and push the
// requested value; the re-render sets the element's attribute.
//
//   <ui-switch id="x" phx-hook="UiChange" data-change="checkedchange"
//              data-event="toggle" phx-value-id="3" checked>
export const UiChange = {
  mounted() {
    this.type = this.el.dataset.change
    this.onChange = e => {
      if (e.target !== this.el) return
      e.preventDefault()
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
