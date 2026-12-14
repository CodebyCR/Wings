// The ElementaryUI counter (Swift → WebAssembly) in the Wings webview, talking to the Swift host
// through WingsClient with the shared types from ../Shared (#7, #8, #9).

const ready = () => eventually(() => document.documentElement.dataset.ready !== undefined, { timeout: 10000 });
const swift = !document.title.includes("JavaScript variant"); // the same specs check the JS variant (#10)
const text = (id) => document.getElementById(id)?.textContent;
const click = (id, times = 1) => { for (let i = 0; i < times; i++) document.getElementById(id).click(); };

test("loads the frontend from wings://app", async () => {
  await ready();
  expect("origin", location.origin, "wings://app");
  expect("initial text", await eventually(() => text("count")), "Count: 0");
  return { readyMs: Number(document.documentElement.dataset.ready), frontend: swift ? "swift" : "js" };
});

test("a reset with nothing to reset shows the host's error code", async () => {
  await ready();
  click("reset");
  // ResetCounter → host throws CommandError("nothing_to_reset") → WingsError in Swift → shown.
  await eventually(() => text("error") === "nothing_to_reset");
});

test("every click reaches the host, in order, and the typed stats come back", async () => {
  await ready();
  click("increment", 5); // synchronously, faster than the round trips
  // CounterChanged ×5 (Wings.emit) → host → CounterStatsQuery (Wings.invoke) → CounterStats in Swift.
  await eventually(() => text("host") === "Host: 5 changes, last 5", { timeout: 5000 });
  expect("count", text("count"), "Count: 5");
  expect("error cleared", text("error"), "");
  const stats = await wings.invoke("counterStats");
  expect("host lastCount", stats.lastCount, 5);
  expect("host changes", stats.changes, 5);
});

test("the host's event reaches Swift (Wings.events)", async () => {
  await ready();
  click("reset");
  // ResetCounter → host emits CounterReset → for await in the frontend's .task → state updates.
  await eventually(() => text("host") === "Host: reset (was 5)");
  expect("count", text("count"), "Count: 0");
  expect("host stats", (await wings.invoke("counterStats")).changes, 0);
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
