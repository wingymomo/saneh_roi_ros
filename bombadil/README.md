# Bombadil UI properties

[Bombadil](https://github.com/antithesishq/bombadil) (v0.8.0, from npm) clicks,
types and navigates through the app at random. It checks properties
(LTL formulas over DOM snapshots) in every state it reaches.

## Run

```sh
(cd bombadil && npm ci)          # once: installs the bombadil CLI + types locally
bin/bombadil                     # phone (390×844) then desktop (1280×800), 2m each
bin/bombadil 30s phone           # quick run
bin/bombadil 5m desktop --headed # watch it in a Chrome window
```

`bin/bombadil` does the following:

- Drops, migrates and seeds its own database, `saneh_roi_ros_bombadil`. It sets
  `BOMBADIL=1`, which switches the dev Repo in `config/runtime.exs`, and refuses
  to run if the Repo resolves to any other database.
- Builds the assets and starts the dev server on port 4102.
- Runs Bombadil with `--exit-on-violation`, then stops the server.

Bombadil has a time budget (`--time-limit`) but no step budget. The script exits
non-zero when a property is violated. Bombadil needs Google Chrome installed.

Traces go to `tmp/bombadil/`. The server log is `tmp/bombadil/server.log`.

```sh
bombadil/node_modules/.bin/bombadil browser inspect tmp/bombadil/<run>.trace   # web UI
bombadil/node_modules/.bin/bombadil trace tmp/bombadil/<run>.trace             # text
```

To replay a run, use the `--reproduce` command that Bombadil prints. The server
from `bin/bombadil` must be running for it.

## Layout

- `spec.ts`: the entry point. It may only export properties and action generators.
- `src/app.ts`: app-wide properties: no LiveView crash or error flash, no HTTP
  error pages, main nav present, steppers ≥ 0.
- `src/orders.ts`: the table plan, the summary, the order menu and the item sheet.
- `src/menu.ts`: `/menu` and the item form.
- `src/actions.ts`: action weights, typing into the search boxes and number
  fields, invalid submits, and the cross-page checks.
- `src/cells.ts` and `src/dom.ts`: shared extractors and DOM helpers.

Some invariants span two pages, such as sold-out on `/menu` and the order menu.
A single snapshot can't see both, so the `crossCheck` custom action
same-origin-fetches the other page's server render and compares the two. It
leaves its verdict on `<html data-bombadil-check>` for the properties to read.

The pages behind ยอดขาย / บัญชี / ตั้งค่า aren't built yet; the nav shows
them greyed out, so no 404 is allowed. `UNBUILT_PATHS` in `src/dom.ts` can
list a path whose 404 should be tolerated. Add new pages to `OWNED_PATHS`.

Typecheck the spec with `(cd bombadil && npm run typecheck)`.
