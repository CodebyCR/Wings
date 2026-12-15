// Streams from Swift (#3): AsyncSequence → for await, with cancellation.

test("iterates a finite stream to the end", async () => {
  const numbers = [];
  for await (const n of wings.stream("countdown", { from: 3, intervalMs: 10 })) numbers.push(n);
  expect("numbers", numbers.join(), "3,2,1");
  await eventually(async () => (await host.openStreams()) === 0);
});

test("an empty stream ends at once", async () => {
  const numbers = [];
  for await (const n of wings.stream("countdown", { from: 0 })) numbers.push(n);
  expect("numbers", numbers.length, 0);
});

test("break cancels the stream in Swift", async () => {
  let seen = 0;
  for await (const time of wings.stream("clock")) {
    expect("type", typeof time, "string");
    if (++seen === 3) break;
  }
  expect("seen", seen, 3);
  expect("closed in Swift", await host.openStreams(), 0);
});

test("an exception in the loop cancels the stream", async () => {
  const error = await rejects((async () => {
    for await (const _ of wings.stream("clock")) throw new Error("boom");
  })());
  expect("message", error.message, "boom");
  expect("closed in Swift", await host.openStreams(), 0);
});

test("errors in the sequence reject next()", async () => {
  const numbers = [];
  const error = await rejects((async () => {
    for await (const n of wings.stream("countdown", { from: 5, intervalMs: 1, failAt: 3 })) numbers.push(n);
  })());
  expect("before the error", numbers.join(), "5,4");
  expect("code", error.code, "countdown_failed");
  expect("closed in Swift", await host.openStreams(), 0);
});

test("errors when starting reject the first next()", async () => {
  const error = await rejects(wings.stream("countdown", { from: -1 }).next());
  expect("code", error.code, "out_of_range");
  const unknown = await rejects(wings.stream("noSuchStream").next());
  expect("unknown", unknown.code, "unknown_command");
  const badArgs = await rejects(wings.stream("countdown", { from: "x" }).next());
  expect("bad args", badArgs.code, "invalid_arguments");
});

test("streams run independently and in parallel", async () => {
  const collect = async (from) => {
    const out = [];
    for await (const n of wings.stream("countdown", { from, intervalMs: 5 })) out.push(n);
    return out.join();
  };
  const [a, b] = await Promise.all([collect(3), collect(4)]);
  expect("a", a, "3,2,1");
  expect("b", b, "4,3,2,1");
});

test("next() calls without await stay in order", async () => {
  const iterator = wings.stream("countdown", { from: 3, intervalMs: 1 });
  const results = await Promise.all([iterator.next(), iterator.next(), iterator.next(), iterator.next()]);
  expect("values", results.map((r) => r.done ? "done" : r.value).join(), "3,2,1,done");
});

test("a stream that is never started costs nothing", async () => {
  const unused = wings.stream("clock");
  expect("not opened", await host.openStreams(), 0);
  expect("return() works anyway", (await unused.return()).done, true);
});

test("invoke can't open stream commands", async () => {
  const error = await rejects(wings.invoke("clock"));
  expect("code", error.code, "unknown_command");
});

test("the demo's count button runs one countdown at a time", async () => {
  const button = document.getElementById("countdown");
  const output = document.getElementById("count");
  button.click();
  expect("disabled while counting", button.disabled, true);
  button.click(); // ignored
  await eventually(() => output.textContent.endsWith("🚀"), { timeout: 5000 });
  expect("one countdown", output.textContent, "5 4 3 2 1 🚀");
  expect("enabled again", button.disabled, false);
});
