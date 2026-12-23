// Plugins the demo installs: files ($app read-only, $scratch), dialogs, clipboard.

test("writes, reads and lists files", async () => {
  await wings.invoke("fs.writeText", { path: "$scratch/hello.txt", contents: "Hällo 🪽" });
  expect("text", await wings.invoke("fs.readText", { path: "$scratch/hello.txt" }), "Hällo 🪽");
  await wings.invokeBinary("fs.write", new Uint8Array([1, 2, 255]), { path: "$scratch/bytes.bin" });
  const bytes = new Uint8Array(await (await wings.invokeBinary("fs.read", undefined, { path: "$scratch/bytes.bin" })).arrayBuffer());
  expect("bytes", bytes.join(), "1,2,255");
  const entries = await wings.invoke("fs.list", { path: "$scratch" });
  expect("names", entries.map((e) => e.name).join(), "bytes.bin,hello.txt");
  assert(Math.abs(Date.now() - entries[0].modified) < 60000, `modified: ${entries[0].modified}`);
});

test("stays inside the app's folders", async () => {
  assert((await wings.invoke("fs.readText", { path: "$app/index.html" })).includes("<html"), "index.html");
  const refused = async (promise) => (await rejects(promise)).code;
  expect("read-only", await refused(wings.invoke("fs.writeText", { path: "$app/x.txt", contents: "" })), "forbidden_path");
  expect("dots", await refused(wings.invoke("fs.readText", { path: "$scratch/../x" })), "forbidden_path");
  expect("binary", await refused(wings.invokeBinary("fs.read", undefined, { path: "$scratch/../x" })), "forbidden_path");
  const absolute = host.platform === "windows" ? "C:\\Windows\\win.ini" : "/etc/hosts";
  expect("absolute", await refused(wings.invoke("fs.readText", { path: absolute })), "forbidden_path");
});

test("a picked file can be read, a cancelled dialog gives nothing", async () => {
  await host.answerDialogs({ paths: ["$scratch/hello.txt"] }, {}, { ok: true });
  const [path] = await wings.invoke("dialog.open", { filters: [{ name: "Text", extensions: ["txt"] }] });
  assert(!path.startsWith("$") && path.endsWith("hello.txt"), path);
  expect("text", await wings.invoke("fs.readText", { path }), "Hällo 🪽");
  expect("cancelled", await wings.invoke("dialog.save", { suggestedName: "a.txt" }), null);
  expect("confirm", await wings.invoke("dialog.confirm", { title: "Sure?" }), true);
  expect("no answer left", await wings.invoke("dialog.confirm", { title: "Sure?" }), false);
});

test("reads and writes the clipboard", async () => {
  const before = await wings.invoke("clipboard.readText"); // give it back: it is the user's
  try {
    await wings.invoke("clipboard.writeText", { text: "Wings 🪽\nzwei" });
    expect("text", (await wings.invoke("clipboard.readText")).replaceAll("\r\n", "\n"), "Wings 🪽\nzwei");
  } finally {
    if (before !== null) await wings.invoke("clipboard.writeText", { text: before });
  }
});
