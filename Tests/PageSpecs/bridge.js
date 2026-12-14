// Round trips through wings.invoke and events from Swift (WingsDemo's commands).

test("invokes a command with arguments", async () => {
  expect("greeting", await wings.invoke("greet", { name: "Self-Test" }), "Hello Self-Test, from Swift! 🪽");
});

test("returns typed results as objects", async () => {
  const info = await wings.invoke("systemInfo");
  assert(Number.isInteger(info.processorCount) && info.processorCount > 0, `processorCount: ${info.processorCount}`);
  expect("hostName type", typeof info.hostName, "string");
});

test("rejects unknown commands with a code", async () => {
  const error = await rejects(wings.invoke("doesNotExist"));
  expect("code", error.code, "unknown_command");
});

test("rejects bad arguments", async () => {
  const error = await rejects(wings.invoke("greet", { name: 42 }));
  expect("code", error.code, "invalid_arguments");
});

test("receives events from Swift", async () => {
  let tick;
  const stop = wings.listen("tick", (value) => { tick = value; });
  await eventually(() => tick, { timeout: 3000 });
  stop();
  expect("tick type", typeof tick, "string");
});

test("exposes only the public bridge API", () => {
  expect("keys", Object.keys(wings).join(), "invoke,invokeBinary,stream,emit,listen,_emit");
  expect("frozen", Object.isFrozen(wings), true);
});
