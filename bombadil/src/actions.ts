// Action generators: Bombadil's defaults (minus the nav links to pages that
// are not built yet), typing into the search boxes and the item form, and
// custom actions for invalid submits and cross-page checks.
import { always } from "@antithesishq/bombadil";
import {
  actions,
  extract,
  registerCustomAction,
  weighted,
  type ActionTemplate,
} from "@antithesishq/bombadil/browser";
import { isAction } from "@antithesishq/bombadil/actions";
import {
  back,
  clicks,
  inputs,
  navigation,
  scroll,
  waitOnce,
} from "@antithesishq/bombadil/browser/defaults/actions";
import { crossCheck } from "./cells.ts";
import {
  int,
  isOwnedPath,
  sum,
  summaryDrafts,
  text,
  UNBUILT_PATHS,
} from "./dom.ts";

const page = extract((state) => {
  const d = state.document;
  const active = d.activeElement;
  return {
    path: state.window.location.pathname,
    search: state.window.location.search,
    active:
      active instanceof HTMLInputElement || active instanceof HTMLTextAreaElement
        ? {
            type: active instanceof HTMLInputElement ? active.type : "textarea",
            name: active.name,
            filled: active.value !== "",
          }
        : null,
    itemForm: d.getElementById("item-form") !== null,
    itemSheet: d.getElementById("order-item") !== null,
    // Below md the main nav only shows on / and /menu; from md up it is a
    // side nav on every page.
    narrow: state.window.innerWidth < 768,
    menuSearching:
      ((d.getElementById("menu-search-q") as HTMLInputElement | null)?.value ?? "") !== "",
  };
});

// ---------------------------------------------------------------- clicks

// ยอดขาย / บัญชี / ตั้งค่า are enabled for the owner but have no page yet, so
// following them only re-finds the same 404.
const appClicks = clicks.filter(
  (action) =>
    !(
      isAction(action, "Click") &&
      UNBUILT_PATHS.includes(action.Click.fingerprint.href ?? "")
    ),
);

const clickedId = (action: ActionTemplate) =>
  isAction(action, "Click") ? (action.Click.fingerprint.id ?? "") : "";

// The item sheet has dozens of option chips; on their own they would take
// most clicks, so they get a share of their own.
const isChip = (action: ActionTemplate) => /^(option|size)-\d/.test(clickedId(action));
const chipClicks = appClicks.filter(isChip);

// Main nav items: รับออเดอร์ / จัดการเมนู lead somewhere; ยอดขาย / บัญชี /
// ตั้งค่า are greyed out and only show a "ยังไม่เปิดใช้งาน" toast.
const UNBUILT_NAV = /^bottom-nav-(sales|accounts|settings)$/;
const isNav = (action: ActionTemplate) => clickedId(action).startsWith("bottom-nav-");
const builtNavClicks = appClicks.filter(
  (action) => isNav(action) && !UNBUILT_NAV.test(clickedId(action)),
);
const unbuiltNavClicks = appClicks.filter((action) => UNBUILT_NAV.test(clickedId(action)));

// Nav clicks are kept out of the general pool: the desktop side nav is on
// every page and would otherwise pull every run back to / and /menu before
// an order gets anywhere. Phones only show the nav on / and /menu, so they
// get a boost there to reach both halves of the app.
const otherClicks = appClicks.filter((action) => !isChip(action) && !isNav(action));
const phoneNavClicks = builtNavClicks.when(() => page.current.narrow);
const desktopNavClicks = builtNavClicks.when(() => !page.current.narrow);

// On the item sheet, pick options and add: a required group keeps
// #add-line disabled until something is chosen, so without a push most
// visits leave before an order line is ever made.
const isSheetControl = (action: ActionTemplate) =>
  isChip(action) || /^(add-line|add-another)$/.test(clickedId(action));
const sheetClicks = appClicks
  .filter(isSheetControl)
  .when(() => page.current.itemSheet);

// ---------------------------------------------------------------- typing

// The default `inputs` skip type="search"; type menu names, short names and
// nonsense into both search boxes.
const typeSearch = actions((): ActionTemplate[] => {
  if (page.current.active?.type !== "search") return [];
  return [
    { TypeText: { text: { Regexp: "(ตก|เย็น|ข้าว|ไก่|โค้ก|น้ำ|ชา|ขนม|zz|1)" } } },
    { PressKey: { code: 8 } },
  ];
});

// Prices: the defaults only type digits, so also try negative numbers.
const typeNegativePrice = actions((): ActionTemplate[] => {
  const active = page.current.active;
  if (!page.current.itemForm || active?.type !== "number") return [];
  return [{ TypeText: { text: { Regexp: "-[0-9]{1,3}" } } }];
});

// The cash box on the bill is type="text"; type amounts (and some junk).
const typeCash = actions((): ActionTemplate[] => {
  if (page.current.active?.name !== "cash[received]") return [];
  return [
    { TypeText: { text: { Regexp: "[1-9][0-9]{0,3}" } } },
    { TypeText: { text: { Regexp: "(-5|0|1,000|abc)" } } },
    { PressKey: { code: 8 } },
  ];
});

const clearField = registerCustomAction(
  "clearField",
  async (document: Document) => {
    const el = document.activeElement;
    if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement) {
      el.value = "";
      el.dispatchEvent(new Event("input", { bubbles: true }));
    }
  },
);

const clearFocusedField = actions((): ActionTemplate[] =>
  page.current.active?.filled ? [clearField()] : [],
);

// ---------------------------------------------------------------- invalid submit

async function waitFor(window: Window, done: () => boolean, ms: number) {
  const until = Date.now() + ms;
  while (!done() && Date.now() < until) {
    await new Promise((resolve) => window.setTimeout(resolve, 50));
  }
}

/** Blanks the name or makes the first price negative, then saves. */
const submitInvalidItem = registerCustomAction(
  "submitInvalidItem",
  async (document: Document, window: Window, kind: string) => {
    const form = document.getElementById("item-form") as HTMLFormElement | null;
    const save = document.getElementById("save-item") as HTMLButtonElement | null;
    if (!form || !save) throw new Error("item form not found");

    const field =
      kind === "blank-name"
        ? form.querySelector<HTMLInputElement>('input[name="item[name]"]')
        : form.querySelector<HTMLInputElement>('input[name$="[price]"]');
    if (!field) throw new Error(`no field for ${kind}`);

    field.value = kind === "blank-name" ? "   " : "-5";
    field.dispatchEvent(new Event("input", { bubbles: true }));
    await waitFor(window, () => !form.classList.contains("phx-change-loading"), 2000);

    const path = window.location.pathname;
    save.click();
    // Let the reply land, so the next state shows the outcome.
    await waitFor(
      window,
      () =>
        window.location.pathname !== path ||
        form.querySelector('[aria-invalid="true"]') !== null,
      2000,
    );
  },
);

const invalidSubmits = actions((): ActionTemplate[] =>
  page.current.itemForm && /^\/menu\/(new|\d+\/edit)$/.test(page.current.path)
    ? [submitInvalidItem("blank-name"), submitInvalidItem("negative-price")]
    : [],
);

// ---------------------------------------------------------------- cross-page checks

// Snapshots only see one page, so this action fetches the other page's
// server render and compares, leaving the verdict on <html> for `crossCheck`.
const runCrossCheck = registerCustomAction(
  "crossCheck",
  async (document: Document, window: Window) => {
    const root = document.documentElement;
    root.removeAttribute("data-bombadil-check");
    const report = (check: string, problems: string[]) =>
      root.setAttribute(
        "data-bombadil-check",
        JSON.stringify({ check, ok: problems.length === 0, detail: problems.join("; ") }),
      );
    // Compare settled pages only: wait for LiveView's in-flight events to be
    // acknowledged, and give up if this page changes while fetching.
    const main = () => document.querySelector("[data-phx-main]")?.innerHTML ?? "";
    const busy = () =>
      document.querySelector(
        ".phx-loading, .phx-click-loading, .phx-change-loading, .phx-submit-loading",
      ) !== null;
    await waitFor(window, () => !busy(), 2000);
    if (busy()) return;
    const before = main();
    const fetchPage = async (url: string) => {
      const res = await window.fetch(url, { credentials: "same-origin" });
      if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
      const html = new DOMParser().parseFromString(await res.text(), "text/html");
      return main() === before ? html : null;
    };

    const path = window.location.pathname;
    const params = new URLSearchParams(window.location.search);
    const table = /^\/tables\/(\d+)/.exec(path)?.[1];

    // During a live navigation the DOM can already show the next page while
    // the URL still names the previous one: only check when both agree.
    const on = (id: string) => document.getElementById(id) !== null;

    if (path === "/menu" && on("menu-manage")) {
      // Sold-out switches ↔ the order menu of the same category.
      const category = params.get("category");
      const other = await fetchPage(
        `/tables/1/menu${category ? `?category=${category}` : ""}`,
      );
      if (!other) return;
      const problems: string[] = [];
      for (const row of Array.from(document.querySelectorAll('#menu-items > [id^="items-"]'))) {
        const id = row.id.slice("items-".length);
        const entries = Array.from(
          other.querySelectorAll(`#order-entries > [id="entries-${id}"], #order-entries > [id^="entries-${id}-"]`),
        );
        if (entries.length === 0) continue;
        const soldOut = row.hasAttribute("data-sold-out");
        if (!entries.every((e) => e.hasAttribute("data-sold-out") === soldOut)) {
          problems.push(`item ${id}: /menu says sold out=${soldOut}, order menu disagrees`);
        }
      }
      report("soldOutReachesOrderMenu", problems);
    } else if (table && /^\/tables\/\d+\/menu$/.test(path) && on("order-menu")) {
      // Order bar ↔ the unsent lines on the summary.
      const other = await fetchPage(`/tables/${table}`);
      if (!other) return;
      const drafts = summaryDrafts(other);
      const count = sum(drafts.map((l) => l.quantity ?? NaN));
      const total = sum(drafts.map((l) => l.total ?? NaN));
      const bar = document.getElementById("order-bar");
      const barCount = bar ? int(text(document.getElementById("order-bar-count"))) : 0;
      const barTotal = bar ? int(text(document.getElementById("order-bar-total"))) : 0;
      report(
        "orderBarMatchesSummary",
        barCount === count && barTotal === total
          ? []
          : [`bar ${barCount} items / ${barTotal} บาท, summary ${count} items / ${total} บาท`],
      );
    } else if (table && /^\/tables\/\d+\/pay$/.test(path) && on("bill")) {
      // The bill ↔ the summary's total of every sent round.
      const other = await fetchPage(`/tables/${table}`);
      if (!other) return;
      const summaryTotal = int(text(other.querySelector('#summary-footer [data-role="total"]')));
      const billTotal = int(text(document.getElementById("bill-total")));
      report(
        "billMatchesSummary",
        summaryTotal === billTotal
          ? []
          : [`table ${table}: bill ${billTotal} บาท, summary ${summaryTotal} บาท`],
      );
    } else if (table && /^\/tables\/\d+$/.test(path) && on("order-summary")) {
      // Summary ↔ the table's tile on the table plan. Both are read now, so
      // a table freed by payment is fine as long as both agree.
      const other = await fetchPage("/");
      if (!other) return;
      const tile = other.querySelector(`#tables > [aria-label^="โต๊ะ ${table} "]`);
      const sent = document.querySelectorAll("#sent-rounds > article").length;
      const busy = tile?.hasAttribute("data-busy") === true;
      report(
        "tableTileMatchesSummary",
        tile && busy === sent > 0
          ? []
          : [`table ${table}: tile busy=${busy}, summary has ${sent} sent rounds`],
      );
    }
  },
);

const crossChecks = actions((): ActionTemplate[] => {
  const { path, menuSearching } = page.current;
  const applies =
    (path === "/menu" && !menuSearching) || /^\/tables\/\d+(\/menu|\/pay)?$/.test(path);
  return applies ? [runCrossCheck()] : [];
});

/** Sold-out switches on /menu are what the order menu shows. */
export const soldOutReachesOrderMenu = always(
  () => crossCheck.current?.check !== "soldOutReachesOrderMenu" || crossCheck.current.ok,
);

/** The order bar's count and total are the summary's unsent lines. */
export const orderBarMatchesSummary = always(
  () => crossCheck.current?.check !== "orderBarMatchesSummary" || crossCheck.current.ok,
);

/** The bill charges what the summary totals. */
export const billMatchesSummary = always(
  () => crossCheck.current?.check !== "billMatchesSummary" || crossCheck.current.ok,
);

/** A table's tile is busy exactly when its summary has sent rounds. */
export const tableTileMatchesSummary = always(
  () => crossCheck.current?.check !== "tableTileMatchesSummary" || crossCheck.current.ok,
);

// ---------------------------------------------------------------- all actions

const inApp = () => isOwnedPath(page.current.path);

// Anywhere else (a 404, the dev error page, …) the only way is back.
export const leaveForeignPages = back.when(() => !inApp());

export const appActions = weighted([
  [80, otherClicks],
  [25, chipClicks],
  [15, phoneNavClicks],
  [4, desktopNavClicks],
  [2, unbuiltNavClicks],
  [40, sheetClicks],
  [25, inputs],
  [25, typeSearch],
  [5, typeNegativePrice],
  [25, typeCash],
  [5, clearFocusedField],
  [6, invalidSubmits],
  [15, crossChecks],
  [30, scroll],
  [10, navigation],
  [1, waitOnce],
]).when(inApp);
