// App-wide properties: LiveView health, flashes, navigation, steppers.
import { always } from "@antithesishq/bombadil";
import { extract } from "@antithesishq/bombadil/browser";
import { int, isOwnedPath, text, UNBUILT_PATHS } from "./dom.ts";

const health = extract((state) => {
  const d = state.document;
  const shown = (id: string) => {
    const el = d.getElementById(id);
    return el !== null && !el.hasAttribute("hidden");
  };
  return {
    path: state.window.location.pathname,
    html: d.contentType === "text/html",
    liveView: d.querySelector("[data-phx-main]") !== null,
    // LiveView marks its container `phx-error` while a view is crashed or
    // rejoining; the layout's flashes show when the socket is down.
    phxError: d.querySelector(".phx-error") !== null,
    serverError: shown("server-error"),
    clientError: shown("client-error"),
    errorFlash: text(d.getElementById("flash-error")),
    mainNav: d.querySelector("nav#bottom-nav") !== null,
  };
});

const response = extract((state) => {
  const nav = state.window.performance.getEntriesByType("navigation")[0];
  return {
    path: state.window.location.pathname,
    status:
      nav instanceof PerformanceNavigationTiming ? nav.responseStatus : null,
  };
});

/**
 * No page load answers 4xx/5xx (Bombadil's `noHttpErrorCodes`), except a 404
 * on a path listed in `UNBUILT_PATHS` (none today).
 */
export const noHttpErrorPages = always(
  () =>
    (response.current.status ?? 0) < 400 ||
    (response.current.status === 404 &&
      UNBUILT_PATHS.includes(response.current.path)),
);

/** No LiveView ever crashes or loses its socket. */
export const liveViewNeverCrashes = always(
  () =>
    !health.current.phxError &&
    !health.current.serverError &&
    !health.current.clientError,
);

/** Every page this app serves is a LiveView (no dead or foreign pages). */
export const ownedPagesAreLiveViews = always(
  () =>
    !health.current.html ||
    !isOwnedPath(health.current.path) ||
    health.current.liveView,
);

/**
 * The owner may open everything, so no "เปิดได้เฉพาะ…" (or any other) error
 * flash is ever shown.
 */
export const noErrorFlash = always(() => health.current.errorFlash === "");

/**
 * Wherever navigation leads, the page has the main navigation (in the DOM:
 * phones hide it on the focused screens with `max-md:hidden`).
 */
export const mainNavAlwaysPresent = always(
  () =>
    !health.current.html ||
    !isOwnedPath(health.current.path) ||
    health.current.mainNav,
);

// Every − N + control: the stepper in the summary, the counters in the order
// menu and the counted options (ไข่) in the item sheet. Their minimum is 0.
const steppers = extract((state) =>
  Array.from(state.document.querySelectorAll('[id$="-minus"]'))
    .filter((minus) => !minus.id.startsWith("group-max"))
    .map((minus) => {
      const base = minus.id.slice(0, -"-minus".length);
      const value = state.document.getElementById(`${base}-value`);
      // ui-sdk steppers disable − natively (and on their <ui-button>
      // wrapper); a disabled <button> fires no phx-click.
      const wrapper = minus.parentElement?.tagName === "UI-BUTTON" ? minus.parentElement : null;
      const disabled =
        (minus as HTMLButtonElement).disabled ||
        minus.getAttribute("aria-disabled") === "true";
      return {
        id: base,
        value: value ? int(text(value)) : null,
        minusDisabled: disabled,
        wrapperAgrees: wrapper === null || wrapper.hasAttribute("disabled") === disabled,
        minusClickable: !disabled && minus.hasAttribute("phx-click"),
      };
    }),
);

/** Quantities are whole numbers that never go below 0. */
export const steppersNeverBelowMinimum = always(() =>
  steppers.current.every((s) => s.value !== null && s.value >= 0),
);

/** − is disabled (and inert) exactly when the value is at its minimum. */
export const stepperMinusDisabledAtMinimum = always(() =>
  steppers.current.every(
    (s) =>
      s.minusDisabled === (s.value === 0) &&
      s.minusClickable === !s.minusDisabled &&
      s.wrapperAgrees,
  ),
);
