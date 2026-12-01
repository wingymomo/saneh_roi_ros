// Menu management: /menu, /menu/new, /menu/:id/edit.
import { always, eventually, now } from "@antithesishq/bombadil";
import { extract } from "@antithesishq/bombadil/browser";
import { int, text } from "./dom.ts";
import { lastCustomAction } from "./cells.ts";

const menuList = extract((state) => {
  const d = state.document;
  if (state.window.location.pathname !== "/menu") return null;
  const list = d.getElementById("menu-items");
  if (!list) return null;
  const status = /(\d+)\D+(\d+)/.exec(text(d.getElementById("menu-status")));

  return {
    status: status ? { onSale: +status[1]!, soldOut: +status[2]! } : null,
    title: text(d.getElementById("menu-list-title")),
    rows: Array.from(list.querySelectorAll(':scope > [id^="items-"]')).map(
      (row) => ({
        id: row.id,
        soldOut: row.hasAttribute("data-sold-out"),
        switchOn:
          d.getElementById(`${row.id}-switch`)?.getAttribute("aria-checked") ===
          "true",
        // The item name, without the "หมด" tag next to it.
        name: Array.from(
          row.querySelector("a > span > span:first-child")?.childNodes ?? [],
        )
          .filter((n) => n.nodeType === 3)
          .map((n) => n.textContent ?? "")
          .join("")
          .trim(),
        tagged: row.querySelector("a > span > span:first-child > *") !== null,
        subtitle: text(row.querySelector("a > span > span:last-child")),
      }),
    ),
  };
});

/** A row is grey with "หมด" exactly when its switch is off. */
export const soldOutRowMatchesSwitch = always(() =>
  (menuList.current?.rows ?? []).every(
    (r) => r.soldOut === !r.switchOn && r.tagged === r.soldOut,
  ),
);

/** "เปิดขาย N · หมดวันนี้ M" is consistent with the rows on screen. */
export const menuStatusCoversVisibleRows = always(() => {
  const m = menuList.current;
  if (!m) return true;
  const soldOut = m.rows.filter((r) => r.soldOut).length;
  return (
    m.status !== null &&
    soldOut <= m.status.soldOut &&
    m.rows.length - soldOut <= m.status.onSale
  );
});

/** The list heading counts the rows ("ก๋วยเตี๋ยว 10 เมนู"). */
export const menuListTitleCountsRows = always(() => {
  const m = menuList.current;
  if (!m) return true;
  return int(m.title.replace(/“.*”/, "")) === m.rows.length;
});

/** No saved item has a blank name or a negative price. */
export const savedItemsAreValid = always(() =>
  (menuList.current?.rows ?? []).every(
    (r) => r.name !== "" && !/(^|[^\d])-\s*\d/.test(r.subtitle),
  ),
);

// ---------------------------------------------------------------- item form

const itemForm = extract((state) => {
  const d = state.document;
  const path = state.window.location.pathname;
  const form = d.getElementById("item-form");
  return {
    onForm: /^\/menu\/(new|\d+\/edit)$/.test(path) && form !== null,
    invalid: form ? form.querySelectorAll('[aria-invalid="true"]').length : 0,
    errors: form
      ? Array.from(form.querySelectorAll(".text-danger")).map((el) => text(el))
      : [],
  };
});

/**
 * Submitting an item with a blank name or a negative price (the
 * `submitInvalidItem` action) never saves it: the form stays, with the error.
 */
export const invalidItemIsRejected = always(
  now(() => lastCustomAction.current === "submitInvalidItem").implies(
    eventually(
      () =>
        itemForm.current.onForm &&
        itemForm.current.invalid > 0 &&
        itemForm.current.errors.some((e) => e !== ""),
    ).within(3, "seconds"),
  ),
);
