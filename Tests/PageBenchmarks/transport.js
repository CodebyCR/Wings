// Bridge transport (#16): small calls over the message handler (macOS default) vs. fetch("wings://ipc/").
// Run with the message transport, so both carriers exist:
//   WINGS_PAGE_TESTS=Tests/PageBenchmarks/transport.js swift run -c release WingsDemo
const median = (values) => values.sort((a, b) => a - b)[Math.floor(values.length / 2)];
// performance.now() is coarse in WebKit (1 ms): time batches of calls and divide.
const measure = async (calls, fn) => {
  for (let i = 0; i < 50; i++) await fn();
  const runs = [];
  for (let run = 0; run < 5; run++) {
    const start = performance.now();
    for (let i = 0; i < calls; i++) await fn();
    runs.push((performance.now() - start) / calls);
  }
  return +median(runs).toFixed(3);
};
const perSecond = async (count, fn) => {
  const start = performance.now();
  await Promise.all(Array.from({ length: count }, fn));
  return Math.round(count / ((performance.now() - start) / 1000));
};

test("message handler vs. fetch", async () => {
  const handler = window.webkit?.messageHandlers?.wings;
  assert(handler, "run with the message transport (the default on macOS)");
  // Both refuse the wrong key after the full round trip and check, so they do the same work.
  const body = { command: "greet", arguments: '{"name":"x"}', key: "wrong" };
  const viaMessage = () => handler.postMessage(body);
  const viaFetch = () => fetch("wings://ipc/", { method: "POST", body: JSON.stringify(body) }).then((r) => r.text());
  return {
    messageMs: await measure(1000, viaMessage),
    fetchMs: await measure(1000, viaFetch),
    staticFileFetchMs: await measure(1000, () => fetch("/style.css").then((r) => r.text())),
    messageParallelPerSec: await perSecond(5000, viaMessage),
    fetchParallelPerSec: await perSecond(5000, viaFetch),
  };
}, { timeout: 120000 });
