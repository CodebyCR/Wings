// Wraps a page spec (Tests/PageSpecs/*.js). Runs as the body of an async function in the page
// (`callAsyncJavaScript`), so the spec can use `await` at the top level. Not subject to the CSP.

// WebKit's didFinish can arrive while the document is still "interactive", before module scripts
// (the app's own code) have run. Specs start once the page has fully loaded.
if (document.readyState !== "complete") {
  await new Promise((resolve) => window.addEventListener("load", resolve, { once: true }));
}

const __wingsTests = [];

/**
 * Registers a test. `options.timeout` in ms (default 10 000); `options.skip`: a reason (string) or
 * `true` to report the test as skipped instead of running it.
 */
const test = (name, fn, options = {}) =>
  __wingsTests.push({ name, fn, timeout: options.timeout ?? 10000, skip: options.skip });

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** Throws unless `actual === expected`; returns `actual`. */
const expect = (label, actual, expected) => {
  if (!Object.is(actual, expected)) {
    throw new Error(`${label}: got ${JSON.stringify(actual)}, expected ${JSON.stringify(expected)}`);
  }
  return actual;
};

/** Throws with `message` unless `condition` is truthy. */
const assert = (condition, message = "assertion failed") => {
  if (!condition) throw new Error(message);
};

/** Resolves with the rejection value of `promise`; throws if it resolves. */
const rejects = async (promise) => {
  try { await promise; } catch (error) { return error; }
  throw new Error("expected the promise to reject");
};

/**
 * Retries `fn` until it returns something other than `false`/`undefined`/`null` without throwing
 * (null counts as "not there yet", so `eventually(() => document.getElementById("x"))` waits),
 * for effects that happen asynchronously (events, navigation, DOM updates).
 */
const eventually = async (fn, { timeout = 2000, interval = 25 } = {}) => {
  const end = Date.now() + timeout;
  let last;
  for (;;) {
    try {
      const value = await fn();
      if (value !== false && value !== undefined && value !== null) return value;
      last = new Error("condition not met");
    } catch (error) {
      last = error;
    }
    if (Date.now() > end) throw new Error(`eventually: gave up after ${timeout} ms: ${last?.message ?? last}`);
    await sleep(interval);
  }
};

/** What the host did outside the page while testing. */
const host = Object.freeze({
  /** True when the page comes from a dev server (`WINGS_DEV_URL`) instead of `wings://app`. */
  devMode: location.protocol !== "wings:",
  /** "macos", "linux" or "windows": for checks that only one toolkit can make (e.g. title bar styles). */
  platform: /Macintosh/.test(navigator.userAgent) ? "macos" : /Windows/.test(navigator.userAgent) ? "windows" : "linux",
  /** URLs handed to `WingsApp.openExternally` (recorded instead of opening a browser). */
  openedExternally: () => wings.invoke("__wings_test_openedExternally"),
  /** Number of streams Swift still holds open for a window's page. */
  openStreams: (label = "main") => wings.invoke("__wings_test_openStreams", { label }),
  /** Open windows: label, title, url, size, minimum size, title bar, opacity, key. */
  windows: () => wings.invoke("__wings_test_windows"),
  /** Runs `script` (body of an async function, should return a string) in another window's page. */
  evaluateIn: (label, script) => wings.invoke("__wings_test_evaluateIn", { label, script }),
  /** Makes a window key (menu events go to the key window). */
  focus: (label) => wings.invoke("__wings_test_focus", { label }),
  /** The menu bar: [{ title, items: [{ title, key, modifiers }] }]. */
  menus: () => wings.invoke("__wings_test_menus"),
  /** Performs a menu item like a click: "Menu/Item". */
  performMenu: (path) => wings.invoke("__wings_test_performMenu", { path }),
  /** Presses OK or Cancel in an open native dialog (Windows); false if none is open. */
  closeDialog: (ok = false) => wings.invoke("__wings_test_closeDialog", { ok }),
  /** Dialogs don't appear in specs unless answered with `{ native: true }`. Answers the next ones: `{ paths: ["$notes/a.md"] }`, `{ ok: true }`, `{}` = cancelled. */
  answerDialogs: (...answers) => wings.invoke("__wings_test_answerDialogs", { answers }),
});

/*__WINGS_SPEC__*/

const __wingsResults = [];
for (const { name, fn, timeout, skip } of __wingsTests) {
  if (skip) {
    __wingsResults.push({ name, ok: true, skipped: skip === true ? "skipped" : String(skip) });
    continue;
  }
  const start = performance.now();
  try {
    const value = await Promise.race([
      fn(),
      new Promise((_, reject) => setTimeout(() => reject(new Error(`timed out after ${timeout} ms`)), timeout)),
    ]);
    // A test may return a value (e.g. measurements); it shows up in the report as `result`.
    const result = value === undefined ? undefined : JSON.stringify(value);
    __wingsResults.push({ name, ok: true, ms: Math.round(performance.now() - start), result });
  } catch (error) {
    const message = error instanceof Error ? error.message : JSON.stringify(error);
    __wingsResults.push({ name, ok: false, error: message, ms: Math.round(performance.now() - start) });
  }
}
return JSON.stringify(__wingsResults);
