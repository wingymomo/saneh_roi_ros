// Ordering: table plan (/), summary (/tables/:n), menu (/tables/:n/menu) and
// the item / edit-line sheet.
//
// A table becomes free again once it is paid (the payment page is built
// elsewhere), so nothing here assumes a busy table stays busy.
import { always } from "@antithesishq/bombadil";
import { extract } from "@antithesishq/bombadil/browser";
import { int, sum, summaryDrafts, summarySentTotals, text } from "./dom.ts";

// ---------------------------------------------------------------- table plan

const tablePlan = extract((state) => {
  const d = state.document;
  if (state.window.location.pathname !== "/") return null;
  const grid = d.getElementById("tables");
  if (!grid) return null;

  const status = /(\d+)\D+(\d+)/.exec(text(d.getElementById("table-status")));
  return {
    status: status ? { busy: +status[1]!, free: +status[2]! } : null,
    tiles: Array.from(grid.children).map((tile) => ({
      id: tile.id,
      number: int(tile.getAttribute("aria-label")),
      busy: tile.hasAttribute("data-busy"),
      queues: text(tile.querySelector('[data-role="queues"]')) || null,
      href: tile.getAttribute("href"),
    })),
  };
});

/**
 * A tile is busy exactly when it lists queue numbers, and opens the summary
 * when busy or the menu when free.
 */
export const tableTileMatchesItsState = always(() =>
  (tablePlan.current?.tiles ?? []).every((t) => {
    const queues = t.queues?.split(" ") ?? [];
    return (
      t.busy === (t.queues !== null) &&
      queues.every((q) => /^#\d+$/.test(q)) &&
      new Set(queues).size === queues.length &&
      t.href ===
        (t.busy ? `/tables/${t.number}` : `/tables/${t.number}/menu`)
    );
  }),
);

/** "มีลูกค้า N โต๊ะ · ว่าง M โต๊ะ" counts the tiles. */
export const tableStatusCountsTiles = always(() => {
  const plan = tablePlan.current;
  if (!plan) return true;
  const busy = plan.tiles.filter((t) => t.busy).length;
  return (
    plan.status !== null &&
    plan.status.busy === busy &&
    plan.status.free === plan.tiles.length - busy
  );
});

// ---------------------------------------------------------------- summary

const summary = extract((state) => {
  const d = state.document;
  if (!/^\/tables\/\d+$/.test(state.window.location.pathname)) return null;
  if (!d.getElementById("order-summary")) return null;
  return {
    drafts: summaryDrafts(d),
    sent: summarySentTotals(d),
    rounds: d.querySelectorAll("#sent-rounds > article").length,
    footerTotal: int(text(d.querySelector('#summary-footer [data-role="total"]'))),
    send: d.getElementById("send-to-kitchen") !== null,
    empty: d.getElementById("order-empty") !== null,
  };
});

/** The footer total is the sum of every visible line, sent or not. */
export const summaryTotalIsSumOfLines = always(() => {
  const s = summary.current;
  if (!s) return true;
  const lines = [...s.drafts.map((l) => l.total), ...s.sent];
  return (
    lines.every((t) => t !== null && t >= 0) &&
    s.footerTotal === sum(lines as number[])
  );
});

/** An unsent line always has at least one of its item (0 removes it). */
export const draftLinesHavePositiveQuantity = always(() =>
  (summary.current?.drafts ?? []).every(
    (l) => l.quantity !== null && l.quantity >= 1,
  ),
);

/** "ส่งเข้าครัว" shows exactly when there is something unsent. */
export const sendButtonOnlyWithDrafts = always(() => {
  const s = summary.current;
  if (!s) return true;
  return (
    s.send === s.drafts.length > 0 &&
    s.empty === (s.drafts.length === 0 && s.rounds === 0)
  );
});

// ---------------------------------------------------------------- order menu

const orderMenu = extract((state) => {
  const d = state.document;
  if (!/^\/tables\/\d+\/menu$/.test(state.window.location.pathname))
    return null;
  const entries = d.getElementById("order-entries");
  if (!entries) return null;
  const bar = d.getElementById("order-bar");

  return {
    bar: bar
      ? {
          count: int(text(d.getElementById("order-bar-count"))),
          total: int(text(d.getElementById("order-bar-total"))),
        }
      : null,
    // Ordered badges (items with options, price buttons) and counter values.
    visibleCounts: [
      ...Array.from(entries.querySelectorAll('[id$="-count"]')),
      ...Array.from(entries.querySelectorAll('[id$="-value"]')),
    ].map((el) => int(text(el)) ?? -1),
    soldOut: Array.from(entries.querySelectorAll("[data-sold-out]")).map(
      (el) => ({
        id: el.id,
        tag: el.tagName,
        controls: el.querySelectorAll("a, button, [phx-click]").length,
      }),
    ),
  };
});

/** The order bar shows only with a positive count and a non-negative total. */
export const orderBarIsWellFormed = always(() => {
  const bar = orderMenu.current?.bar;
  return (
    bar == null ||
    (bar.count !== null && bar.count >= 1 && bar.total !== null && bar.total >= 0)
  );
});

/**
 * The order bar counts every unsent item of the table, so it is at least
 * what the visible category shows as ordered (0 without a bar).
 */
export const orderBarCoversVisibleCounts = always(() => {
  const m = orderMenu.current;
  if (!m) return true;
  return (
    m.visibleCounts.every((c) => c >= 0) &&
    sum(m.visibleCounts) <= (m.bar?.count ?? 0)
  );
});

/** A sold-out item (หมดวันนี้) cannot be tapped or stepped. */
export const soldOutItemsCannotBeOrdered = always(() =>
  (orderMenu.current?.soldOut ?? []).every(
    (e) => e.tag !== "A" && e.controls === 0,
  ),
);

// ---------------------------------------------------------------- item sheet

const itemSheet = extract((state) => {
  const d = state.document;
  const path = state.window.location.pathname;
  if (!/^\/tables\/\d+\/(menu\/\d+|lines\/\d+\/edit)$/.test(path)) return null;
  if (!d.getElementById("order-item")) return null;
  const add = d.getElementById("add-line") as HTMLButtonElement | null;
  const another = d.getElementById("add-another") as HTMLButtonElement | null;

  return {
    groups: Array.from(d.querySelectorAll('section[id^="section-group-"]')).map(
      (section) => {
        const caption = text(section.querySelector(":scope > div > span"));
        const counts = Array.from(section.querySelectorAll('[id$="-value"]'))
          .map((el) => int(text(el)) ?? 0)
          .filter((n) => n > 0).length;
        return {
          id: section.id,
          name: text(section.querySelector(":scope > div > h2")),
          requiredSingle: caption === "ต้องเลือก 1",
          single: caption === "ต้องเลือก 1" || caption === "เลือก 1 · ไม่เลือกก็ได้",
          picked:
            section.querySelectorAll('button[aria-pressed="true"]').length + counts,
        };
      },
    ),
    sizes: d.querySelector("#section-size")
      ? d.querySelectorAll('#section-size button[aria-pressed="true"]').length
      : null,
    add: add ? { disabled: add.disabled, label: text(add) } : null,
    another: another ? { disabled: another.disabled } : null,
  };
});

/**
 * A required option group (เส้น, ไก่, …) blocks adding until something is
 * chosen: an unpicked "ต้องเลือก 1" group disables the add buttons, and they
 * are only ever disabled by naming a group ("เลือก<group>ก่อน") that really
 * has nothing picked. (Multi-choice groups can be required too; their caption
 * does not say so, hence the second half.)
 */
export const requiredGroupBlocksAdding = always(() => {
  const s = itemSheet.current;
  if (!s || !s.add) return true;
  const blocking = s.groups.filter(
    (g) => g.picked === 0 && s.add!.label === `เลือก${g.name}ก่อน`,
  );
  const unpickedRequired = s.groups.some(
    (g) => g.requiredSingle && g.picked === 0,
  );
  return (
    (!unpickedRequired || s.add.disabled) &&
    s.add.disabled === blocking.length > 0 &&
    (s.another === null || s.another.disabled === s.add.disabled)
  );
});

/** Exactly one size is chosen, and single-choice groups hold at most one. */
export const singleChoiceGroupsHoldOne = always(() => {
  const s = itemSheet.current;
  if (!s) return true;
  return (
    (s.sizes === null || s.sizes === 1) &&
    s.groups.every((g) => !g.single || g.picked <= 1)
  );
});

/** The price on the add button is never negative. */
export const itemPriceNeverNegative = always(() => {
  const label = itemSheet.current?.add?.label;
  if (!label || label.startsWith("เลือก")) return true;
  const price = int(label);
  return price !== null && price >= 0;
});
