// The ElementaryUI counter (Swift → WebAssembly) running in the Wings webview (#7).

const ready = () => eventually(() => document.documentElement.dataset.wasmReady !== undefined, { timeout: 10000 });

test("loads the Swift frontend from wings://app", async () => {
  await ready();
  expect("origin", location.origin, "wings://app");
  const count = await eventually(() => document.getElementById("count"));
  expect("initial text", count.textContent, "Count: 0");
  return { wasmStartMs: Number(document.documentElement.dataset.wasmReady) };
});

test("reacts to clicks (state lives in Swift)", async () => {
  await ready();
  const button = await eventually(() => document.getElementById("increment"));
  for (let i = 0; i < 3; i++) button.click();
  await eventually(() => document.getElementById("count").textContent === "Count: 3");
});

test("the Swift frontend sends shared types to the host", async () => {
  await ready();
  // Events from earlier clicks may still be on their way: start once the host has caught up.
  const shown = () => Number(document.getElementById("count").textContent.replace("Count: ", ""));
  const before = await eventually(async () => {
    const s = await wings.invoke("counterStats");
    return s.lastCount === shown() ? s : false;
  });
  const button = await eventually(() => document.getElementById("increment"));
  for (let i = 0; i < 2; i++) button.click();
  // CounterChanged (Swift, Embedded) → JS object → wings.emit → JSON → Codable on the host.
  const stats = await eventually(async () => {
    const s = await wings.invoke("counterStats");
    return s.changes === before.changes + 2 ? s : false;
  });
  expect("lastCount", stats.lastCount, before.lastCount + 2);
  await eventually(() => document.getElementById("count").textContent === `Count: ${stats.lastCount}`);
  expect("keys", Object.keys(stats).sort().join(), "changes,lastCount");
});

test("the Wings bridge works on the same page", async () => {
  const version = await wings.invoke("hostInfo");
  assert(typeof version === "string" && version.includes("Version"), `hostInfo: ${version}`);
});

test("runs under the default CSP (no eval, no inline scripts)", async () => {
  let blocked = false;
  try { eval("1"); } catch { blocked = true; }
  expect("eval blocked", blocked, true);
});
