// Pure helpers shared by the extractors and custom actions. Extractors run
// inside the page, so these must only use the DOM they are given.

/** Paths this app serves; anywhere else Bombadil only goes back. */
const OWNED_PATHS = [
  /^\/$/,
  /^\/tables\/\d+$/,
  /^\/tables\/\d+\/pay$/,
  /^\/tables\/\d+\/menu(\/\d+)?$/,
  /^\/tables\/\d+\/lines\/\d+\/edit$/,
  /^\/menu$/,
  /^\/menu\/new$/,
  /^\/menu\/\d+\/edit$/,
];

export function isOwnedPath(path: string): boolean {
  return OWNED_PATHS.some((re) => re.test(path));
}

/**
 * Paths whose 404 is tolerated and whose links are not clicked. Empty: the
 * nav greys out items whose page is not built yet (MainNav's `@unbuilt`), so
 * any 404 is now a real broken link.
 */
export const UNBUILT_PATHS: string[] = [];

export function text(el: Element | null | undefined): string {
  return (el?.textContent ?? "").replace(/\s+/g, " ").trim();
}

/** First (optionally negative) integer in `s`, thousands separators allowed. */
export function int(s: string | null | undefined): number | null {
  const m = /(-?)\s*(\d[\d,]*)/.exec(s ?? "");
  if (!m) return null;
  return (m[1] ? -1 : 1) * parseInt(m[2]!.replace(/,/g, ""), 10);
}

export function sum(xs: number[]): number {
  return xs.reduce((a, b) => a + b, 0);
}

/** Draft lines of a summary page (live DOM or a fetched dead render). */
export function summaryDrafts(root: ParentNode) {
  return Array.from(root.querySelectorAll("#draft-lines > [id]")).map(
    (line) => ({
      id: line.id,
      quantity: int(text(root.querySelector(`[id="${line.id}-qty-value"]`))),
      total: int(text(line.querySelector(":scope > div:last-child > b"))),
    }),
  );
}

/** Line totals of the rounds already sent, on a summary page. */
export function summarySentTotals(root: ParentNode): (number | null)[] {
  return Array.from(
    root.querySelectorAll(
      "#sent-rounds > article > div:last-child > div > span:last-child",
    ),
  ).map((el) => int(text(el)));
}
