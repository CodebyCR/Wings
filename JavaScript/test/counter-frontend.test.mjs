// The ElementaryCounter JavaScript frontend (WebJS/app.js) tested without a Wings host:
// happy-dom for the DOM, wings-mocks.js for the host – the same flows as the page specs.
import { test, before } from "node:test";
import assert from "node:assert/strict";
import { Window } from "happy-dom";
import { mockInvoke, mockEvents, emitFromHost } from "../wings-mocks.js";

const window = new Window();
globalThis.window = window;
globalThis.document = window.document;
globalThis.HTMLElement = window.HTMLElement;

// A tiny fake host with the same rules as the Swift one (CounterService in the example).
const host = { lastCount: 0, changes: 0 };
let calls;
let events;

before(async () => {
  calls = mockInvoke({
    counterStats: () => ({ ...host }),
    resetCounter: () => {
      if (host.changes === 0) throw { code: "nothing_to_reset", message: "Nothing to reset." };
      const previous = host.lastCount;
      Object.assign(host, { lastCount: 0, changes: 0 });
      setTimeout(() => emitFromHost("counterReset", { previousCount: previous }));
      return { ...host };
    },
  });
  events = mockEvents({ counterChanged: ({ count }) => Object.assign(host, { lastCount: count, changes: host.changes + 1 }) });
  await import("../../Examples/ElementaryCounter/Host/Sources/ElementaryCounter/WebJS/app.js");
});

const text = (id) => document.getElementById(id).textContent;
const click = (id, times = 1) => { for (let i = 0; i < times; i++) document.getElementById(id).click(); };
const eventually = async (check, timeout = 1000) => {
  const end = Date.now() + timeout;
  while (!check()) {
    if (Date.now() > end) throw new Error("condition not met");
    await new Promise((r) => setTimeout(r, 5));
  }
};

test("renders the counter", () => {
  assert.equal(text("count"), "Count: 0");
  assert.ok(document.documentElement.dataset.ready !== undefined);
});

test("a reset with nothing to reset shows the host's error code", async () => {
  click("reset");
  await eventually(() => text("error") === "nothing_to_reset");
});

test("every click reaches the host in order, the stats come back", async () => {
  click("increment", 5);
  await eventually(() => text("host") === "Host: 5 changes, last 5");
  assert.equal(text("count"), "Count: 5");
  assert.equal(text("error"), "");
  assert.deepEqual(events.emitted.map((e) => e.payload.count), [1, 2, 3, 4, 5]);
  assert.ok(calls.calls.filter((c) => c.name === "counterStats").length >= 1);
});

test("the host's reset event updates the page", async () => {
  click("reset");
  await eventually(() => text("host") === "Host: reset (was 5)");
  assert.equal(text("count"), "Count: 0");
});
