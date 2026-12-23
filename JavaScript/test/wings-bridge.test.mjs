// The real wings-bridge.js with a fake host (node --test): what page specs can't force in a webview.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(new URL("../../Sources/Wings/Bridge/wings-bridge.js", import.meta.url), "utf8")
  .replace("__WINGS_INVOKE_KEY__", '"k"')
  .replace("__WINGS_TRANSPORT__", '"message"');

/** Runs the bridge; `messages` records what it sends, `answer` maps a message to its reply value. */
const bridge = (answer) => {
  const messages = [];
  const postMessage = async (message) => {
    messages.push(message);
    return JSON.stringify({ ok: true, value: answer(message) ?? null });
  };
  const window = { webkit: { messageHandlers: { wings: { postMessage } } } };
  vm.runInNewContext(source, { window, FinalizationRegistry });
  return { wings: window.wings, messages };
};

const collectUntil = async (condition) => {
  for (let i = 0; i < 100 && !condition(); i++) {
    globalThis.gc();
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
};

const stream = (message) => (message.kind === "stream.open" ? { id: 7 } : { done: false, value: 1 });

test("a stream dropped without break or return() is cancelled once it is collected", async () => {
  const { wings, messages } = bridge(stream);
  await (async () => { await wings.stream("clock").next(); })(); // nothing keeps the iterator
  const cancelled = () => messages.filter((m) => m.kind === "stream.cancel");
  await collectUntil(() => cancelled().length > 0);
  assert.deepEqual(cancelled().map((m) => m.stream), [7]);
});

test("a stream that is still used or already closed is left alone", async () => {
  const { wings, messages } = bridge(stream);
  const used = wings.stream("clock");
  await used.next();
  await (async () => { const closed = wings.stream("clock"); await closed.next(); await closed.return(); })();
  await collectUntil(() => false);
  assert.equal(messages.filter((m) => m.kind === "stream.cancel").length, 1); // from return(), not again when collected
  await used.next();
});
