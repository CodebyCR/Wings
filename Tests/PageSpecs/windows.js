// Several windows, window options, targeted events and menus (#15).

const labels = async () => (await host.windows()).map((w) => w.label).sort().join();
const open = (args) => wings.invoke("openWindow", args);
const inSecond = (script) => host.evaluateIn("second", script);

test("starts with the main window", async () => {
  const windows = await host.windows();
  expect("count", windows.length, 1);
  expect("label", windows[0].label, "main");
  expect("main url", windows[0].url, "wings://app/");
});

test("has the standard menus and the app's own", async () => {
  const menus = await host.menus();
  const titles = menus.map((m) => m.title);
  expect("menu bar", titles.slice(1).join(), "Demo,Edit,Window"); // [0] is the app menu
  const edit = menus.find((m) => m.title === "Edit").items;
  // Without these, ⌘C/⌘V/⌘A don't reach the web view.
  for (const [title, key] of [["Copy", "c"], ["Paste", "v"], ["Cut", "x"], ["Select All", "a"], ["Undo", "z"]]) {
    const item = edit.find((i) => i.title === title);
    assert(item && item.key === key && item.modifiers === "cmd+", `${title}: ${JSON.stringify(item)}`);
  }
  const hello = menus.find((m) => m.title === "Demo").items.find((i) => i.title === "Say Hello");
  expect("shortcut", `${hello.modifiers}${hello.key}`, "shift+cmd+h");
  assert(menus[0].items.some((i) => i.title.startsWith("Quit") && i.key === "q"), "Quit ⌘Q");
});

test("the Edit menu copies and pastes in the page", async () => {
  // Paste must come from the host, not from a page script: Chromium (Windows) refuses execCommand("paste").
  const text = `wings-${Math.random().toString(36).slice(2)}`;
  const source = Object.assign(document.createElement("input"), { value: text });
  const target = document.createElement("input");
  document.body.append(source, target);
  try {
    source.focus();
    source.select();
    // performMenu can return before the webview has run the command (Windows), so wait for each effect:
    // moving the focus too early would copy from the empty target.
    const until = (what, done) => eventually(async () => assert(await done(), `not ${what}`) ?? true, { timeout: 3000 });
    await host.performMenu("Edit/Copy");
    await until("copied", async () => (await wings.invoke("clipboard.readText")) === text);
    target.focus();
    await host.performMenu("Edit/Paste");
    await until("pasted", () => target.value === text);
    await host.performMenu("Edit/Select All");
    await until("selected", () => target.selectionStart === 0 && target.selectionEnd === text.length);
    await host.performMenu("Edit/Cut");
    await until("cut", () => target.value === "");
  } finally {
    source.remove();
    target.remove();
  }
});

test("opens a second window with its options", async () => {
  expect("label", await open({ label: "second", path: "/second.html", title: "Second window", minWidth: 320, minHeight: 220, titleBar: "transparent" }), "second");
  const second = await eventually(async () => (await host.windows()).find((w) => w.label === "second"));
  expect("title", second.title, "Second window");
  expect("url", second.url, "wings://app/second.html");
  expect("min width", second.minWidth, 320);
  expect("min height", second.minHeight, 220);
  if (host.platform === "macos") { // GTK has no transparent title bar; it shows the standard one
    expect("transparent title bar", second.titlebarTransparent, true);
    expect("content under the title bar", second.fullSizeContent, true);
    expect("title visible", second.titleVisible, true);
  }
  // Its page runs with the bridge.
  await eventually(async () => (await inSecond('return document.readyState === "complete" && typeof wings === "object" ? "ok" : null')) === "ok", { timeout: 5000 });
  // The same label again brings the window to the front instead of opening another.
  expect("same label", await open({ label: "second", path: "/second.html", title: "x" }), "second");
  expect("windows", await labels(), "main,second");
});

test("events reach one window or all of them", async () => {
  let mainPings = 0;
  const stop = wings.listen("ping-window", () => { mainPings++; });
  await inSecond('window.__pings = []; wings.listen("ping-window", (m) => window.__pings.push(m)); return "ok";');
  expect("sent", await wings.invoke("pingWindow", { label: "second", message: "only you" }), true);
  await eventually(async () => (await inSecond("return JSON.stringify(window.__pings)")) === '["only you"]');
  await sleep(200);
  expect("main got nothing", mainPings, 0);
  stop();
  // app.emit (the demo's clock) goes to every window.
  await eventually(async () => (await inSecond('return document.getElementById("clock").textContent')) !== "–", { timeout: 3000 });
});

test("menu events go to the key (front-most) window", async () => {
  let heard = 0;
  const stop = wings.listen("menu:hello", () => { heard++; });
  await host.focus("main");
  await eventually(async () => (await host.windows()).find((w) => w.label === "main").isFront);
  await host.performMenu("Demo/Say Hello");
  await eventually(() => heard === 1);
  expect("second not reached", await inSecond('return document.getElementById("menu-event").textContent'), "–");

  await host.focus("second");
  await eventually(async () => (await host.windows()).find((w) => w.label === "second").isFront);
  await host.performMenu("Demo/Say Hello");
  await eventually(async () => (await inSecond('return document.getElementById("menu-event").textContent')) === "received");
  expect("main still once", heard, 1);
  stop();
});

test("a Swift menu action runs (opening an open window focuses it)", async () => {
  await host.performMenu("Demo/Open Second Window");
  expect("still two", await labels(), "main,second");
});

test("links to our own pages open a new window", async () => {
  const link = Object.assign(document.createElement("a"), { href: "/second.html?from=link", target: "_blank" });
  document.body.append(link);
  link.click();
  const opened = await eventually(async () => (await host.windows()).find((w) => w.url.endsWith("/second.html?from=link")));
  assert(opened.label.startsWith("window-"), opened.label);
  expect("main stays", location.href, "wings://app/");
  await wings.invoke("closeWindow", { label: opened.label, message: "" });
});

test("reloading a page closes its streams, and the bridge works again", async () => {
  await inSecond('window.__clock = wings.stream("clock"); await window.__clock.next(); window.__before = true; return "ok";');
  expect("open", await host.openStreams("second"), 1);
  await inSecond('setTimeout(() => location.reload(), 0); return "ok";');
  await eventually(async () => (await inSecond('return !window.__before && document.readyState === "complete" && typeof wings === "object" ? "ok" : null')) === "ok", { timeout: 5000 });
  await eventually(async () => (await host.openStreams("second")) === 0);
  expect("invoke", (await inSecond('return await wings.invoke("greet", { name: "again" });')).startsWith("Hello again"), true);
  expect("a new stream stays open", await inSecond('window.__clock = wings.stream("clock"); return typeof (await window.__clock.next()).value;'), "string");
  expect("open again", await host.openStreams("second"), 1);
  await inSecond('await window.__clock.return(); return "ok";');
  expect("closed", await host.openStreams("second"), 0);
});

test("transparent and hidden title bar windows", async () => {
  await open({ label: "glass", path: "/second.html", title: "Glass", transparent: true, titleBar: "hidden" });
  const glass = await eventually(async () => (await host.windows()).find((w) => w.label === "glass"));
  expect("not opaque", glass.opaque, false);
  if (host.platform === "macos") {
    expect("title hidden", glass.titleVisible, false);
    expect("transparent bar", glass.titlebarTransparent, true);
  }
  await wings.invoke("closeWindow", { label: "glass", message: "" });
});

test("a window calls only the commands it may", async () => {
  await open({ label: "limited", path: "/second.html", title: "Limited", commands: ["greet"] });
  const inLimited = (script) => host.evaluateIn("limited", script);
  // Not just readyState: the empty page before the first navigation is "complete" too.
  await eventually(async () => (await inLimited('return location.pathname === "/second.html" && document.readyState === "complete" && typeof wings === "object" ? "ok" : null')) === "ok", { timeout: 5000 });
  const code = (call) => inLimited(`try { await ${call}; return "ok"; } catch (error) { return error.code; }`);
  expect("allowed", await code('wings.invoke("greet", { name: "x" })'), "ok");
  expect("invoke", await code('wings.invoke("systemInfo")'), "forbidden_command");
  expect("unknown command", await code('wings.invoke("noSuchCommand")'), "forbidden_command");
  expect("stream", await code('wings.stream("clock").next()'), "forbidden_command");
  expect("binary", await code('wings.invokeBinary("echoBytes", "x")'), "forbidden_command");
  expect("main window", typeof (await wings.invoke("systemInfo")).hostName, "string");
  await wings.invoke("closeWindow", { label: "limited", message: "" });
});

test("closing a window removes it", async () => {
  expect("closed", await wings.invoke("closeWindow", { label: "second", message: "" }), true);
  await eventually(async () => (await labels()) === "main");
  expect("unknown", await wings.invoke("pingWindow", { label: "second", message: "x" }), false);
});
