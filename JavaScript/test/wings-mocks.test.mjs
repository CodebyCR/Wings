// wings-mocks.js behaves like the real bridge (node --test, no host).
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";
import { mockInvoke, mockEvents, emitFromHost, openMockStreams, clearMocks } from "../wings-mocks.js";

beforeEach(() => clearMocks());

test("has the same API as the real bridge", () => {
  // Run the real wings-bridge.js in a sandbox and compare its keys.
  const source = readFileSync(new URL("../../Sources/Wings/Bridge/wings-bridge.js", import.meta.url), "utf8")
    .replace("__WINGS_INVOKE_KEY__", '""')
    .replace("__WINGS_TRANSPORT__", '"fetch"');
  const sandbox = { window: {}, FinalizationRegistry, JSON, Promise, TypeError };
  vm.runInNewContext(source, sandbox);
  mockInvoke({});
  assert.deepEqual(Object.keys(globalThis.wings), Object.keys(sandbox.window.wings));
  assert.ok(Object.isFrozen(globalThis.wings));
});

test("invoke answers from a map or a function, after a JSON round trip", async () => {
  const mock = mockInvoke({
    add: ({ a, b }) => a + b,
    echo: (args) => args,
    later: async () => ({ when: new Date(0) }),
  });
  assert.equal(await wings.invoke("add", { a: 2, b: 3 }), 5);
  // Like the real bridge: undefined fields vanish, Dates become strings, functions disappear.
  assert.deepEqual(await wings.invoke("echo", { keep: 1, gone: undefined, f: () => 1 }), { keep: 1 });
  assert.deepEqual(await wings.invoke("later"), { when: "1970-01-01T00:00:00.000Z" });
  assert.deepEqual(mock.calls.map((c) => c.name), ["add", "echo", "later"]);
  assert.deepEqual(mock.calls[0].args, { a: 2, b: 3 });

  mockInvoke((name, args) => `${name}:${args.x}`);
  assert.equal(await wings.invoke("anything", { x: 1 }), "anything:1");
});

test("errors have the host's shape", async () => {
  mockInvoke({
    nope: () => { throw { code: "not_allowed", message: "No." }; },
    broken: () => { throw new Error("boom"); },
  });
  await assert.rejects(wings.invoke("nope"), { code: "not_allowed", message: "No." });
  await assert.rejects(wings.invoke("broken"), { code: "command_failed", message: "boom" });
  await assert.rejects(wings.invoke("missing"), (e) => e.code === "unknown_command");
});

test("events: emit is recorded and reaches mocked host listeners; host events reach listen", async () => {
  mockInvoke({});
  await assert.rejects(wings.emit("ping", {}), { code: "no_host", message: "Events aren't mocked: call mockEvents() first." });

  const heard = [];
  const events = mockEvents({ ping: (payload) => heard.push(payload) });
  await wings.emit("ping", { n: 1 });
  await wings.emit("other");
  assert.deepEqual(events.emitted, [{ event: "ping", payload: { n: 1 } }, { event: "other", payload: null }]);
  assert.deepEqual(heard, [{ n: 1 }]);
  await assert.rejects(wings.emit("bad name"), TypeError);

  const received = [];
  const stop = wings.listen("tick", (p) => received.push(p));
  emitFromHost("tick", { at: 1 });
  stop();
  emitFromHost("tick", { at: 2 });
  assert.deepEqual(received, [{ at: 1 }]);
  assert.throws(() => emitFromHost("a.b", 1), TypeError);
});

test("streams: arrays, async generators, break closes, errors reject", async () => {
  mockInvoke({
    count: ({ to }) => Array.from({ length: to }, (_, i) => i + 1),
    ticks: async function* () { for (let i = 0; ; i++) yield i; },
    failing: async function* () { yield 1; throw { code: "stream_failed", message: "x" }; },
  });
  const numbers = [];
  for await (const n of wings.stream("count", { to: 3 })) numbers.push(n);
  assert.deepEqual(numbers, [1, 2, 3]);

  for await (const t of wings.stream("ticks")) if (t === 2) break;
  assert.equal(openMockStreams(), 0);

  const seen = [];
  await assert.rejects((async () => { for await (const v of wings.stream("failing")) seen.push(v); })(), { code: "stream_failed" });
  assert.deepEqual(seen, [1]);
  assert.equal(openMockStreams(), 0);
});

test("invokeBinary passes bytes and returns a Blob", async () => {
  mockInvoke({ upper: ({ body, contentType }) => contentType + ":" + new TextDecoder().decode(body).toUpperCase() });
  const blob = await wings.invokeBinary("upper", new Blob(["hi"], { type: "text/plain" }));
  assert.ok(blob instanceof Blob);
  assert.equal(await blob.text(), "text/plain:HI");
  await assert.rejects(wings.invokeBinary("upper", { not: "bytes" }), TypeError);
});

test("clearMocks removes the mock", () => {
  mockInvoke({});
  assert.ok(globalThis.wings);
  clearMocks();
  assert.equal(globalThis.wings, undefined);
});
