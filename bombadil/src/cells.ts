// Cells shared between modules (not exported from the top-level spec, which
// may only export properties and action generators).
import { extract } from "@antithesishq/bombadil/browser";

/** Name of the custom action that led to this state, if it was one. */
export const lastCustomAction = extract((state) => {
  const action = state.lastAction;
  return action !== null && typeof action === "object" && "Custom" in action
    ? action.Custom.name
    : null;
});

/**
 * The latest cross-page check, written onto <html> by the `crossCheck`
 * action (it survives LiveView navigation; a full page load clears it).
 */
export const crossCheck = extract((state) => {
  const raw = state.document.documentElement.getAttribute("data-bombadil-check");
  if (!raw) return null;
  try {
    return JSON.parse(raw) as { check: string; ok: boolean; detail: string };
  } catch {
    return { check: "parse", ok: false, detail: raw };
  }
});
