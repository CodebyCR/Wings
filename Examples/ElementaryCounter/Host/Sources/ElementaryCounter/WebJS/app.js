// The ElementaryCounter frontend in plain JavaScript: same DOM, same behaviour, same host commands and
// events as the Swift version (Frontend/Sources/CounterFrontend/main.swift). Used to compare size,
// startup and build time in #10; it has to pass the same page specs.
// Type-checked against wings.d.ts (generated from ../../../../Shared by wings-typegen, #12):
// command names, arguments, results and event payloads are checked by `Scripts/check-types.sh`.

document.documentElement.dataset.moduleStart = String(Math.round(performance.now()));

/** @type {(tag: string, attributes?: object, text?: string) => HTMLElement} */
const el = (tag, attributes = {}, text = "") => Object.assign(document.createElement(tag), attributes, { textContent: text });

let count = 0;
const countView = el("p", { id: "count" }, "Count: 0");
const increment = el("button", { id: "increment" }, "+1");
const reset = el("button", { id: "reset" }, "Reset on host");
const host = el("p", { id: "host" }, "Host: –");
const error = el("p", { id: "error" });
const root = el("div");
root.append(countView, increment, reset, host, error);
document.body.append(root);

const render = () => { countView.textContent = `Count: ${count}`; };

// Like the Swift version: clicks are queued and reported one after another, in order.
let queue = Promise.resolve();
/** @param {() => Promise<void>} work */
const enqueue = (work) => { queue = queue.then(work, work); };

increment.addEventListener("click", () => {
  count += 1;
  render();
  const value = count;
  enqueue(async () => {
    try {
      await wings.emit("counterChanged", { count: value });
      const stats = await wings.invoke("counterStats", {});
      host.textContent = `Host: ${stats.changes} changes, last ${stats.lastCount}`;
      error.textContent = "";
    } catch (e) {
      error.textContent = e.code;
    }
  });
});

reset.addEventListener("click", () => enqueue(async () => {
  try {
    await wings.invoke("resetCounter", {});
    error.textContent = "";
  } catch (e) {
    error.textContent = e.code;
  }
}));

wings.listen("counterReset", (event) => {
  count = 0;
  render();
  host.textContent = `Host: reset (was ${event.previousCount})`;
});

document.documentElement.dataset.ready = String(Math.round(performance.now()));
