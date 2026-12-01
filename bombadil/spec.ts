// Bombadil specification for saneh_roi_ros: run it with bin/bombadil.
// See README.md in this directory.

// Bombadil's default properties: no uncaught exceptions or unhandled
// rejections, no console errors (the dev server forwards its error logs to
// the browser console). Its `noHttpErrorCodes` is replaced by
// `noHttpErrorPages` in src/app.ts, which knows the pages not built yet.
export {
  noConsoleErrors,
  noUncaughtExceptions,
  noUnhandledPromiseRejections,
} from "@antithesishq/bombadil/browser/defaults/properties";

export * from "./src/app.ts";
export * from "./src/orders.ts";
export * from "./src/menu.ts";
export * from "./src/actions.ts";
