// Events from the page to Swift (#3); WingsDemo answers "ping" with "pong".

test("emits to a Swift listener, which answers", async () => {
  let pong;
  const stop = wings.listen("pong", (value) => { pong = value; });
  await wings.emit("ping", { message: "hi", count: 41 });
  const answer = await eventually(() => pong);
  stop();
  expect("message", answer.message, "HI");
  expect("count", answer.count, 42);
});

test("rejects payloads the listener can't decode", async () => {
  const error = await rejects(wings.emit("ping", { message: 1 }));
  expect("code", error.code, "invalid_payload");
});

test("events nobody listens to are fine", async () => {
  expect("resolves", await wings.emit("nobody/listens:here_-", [1, 2]), undefined);
});

test("event names follow the same rule as in Swift", async () => {
  for (const name of ["", "a b", "a.b", "ä", "a ", "<script>", 42, null]) {
    let threw = false;
    try { await wings.emit(name); } catch (error) { threw = error instanceof TypeError; }
    expect(`emit ${JSON.stringify(name)}`, threw, true);
    threw = false;
    try { wings.listen(name, () => {}); } catch (error) { threw = error instanceof TypeError; }
    expect(`listen ${JSON.stringify(name)}`, threw, true);
  }
});

test("events arrive in the order they were sent", async () => {
  // 200 emits without await; WingsDemo answers each "ping" with a "pong" carrying count + 1.
  const seen = [];
  const stop = wings.listen("pong", (pong) => seen.push(pong.count - 1));
  const sends = [];
  for (let i = 0; i < 200; i++) sends.push(wings.emit("ping", { message: "order", count: i }));
  await Promise.all(sends);
  await eventually(() => seen.length === 200, { timeout: 5000 });
  stop();
  const swapped = seen.filter((value, i) => i > 0 && value < seen[i - 1]).length;
  expect("out of order", swapped, 0);
});
