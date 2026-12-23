// Runs in the real webview: WINGS_SELFTEST=1 swift run MarkdownViewer
const $ = (selector) => document.querySelector(selector);
const ready = () => eventually(() => $("#document h1"), { timeout: 10000 });

test("shows the welcome document with its outline", async () => {
  await ready();
  expect("name", $("#name").textContent, "Welcome.md");
  expect("outline", [...document.querySelectorAll("#outline a")].map((a) => a.textContent).join(), "Welcome,Try it,What it shows,HTML in a file is text");
  expect("rows", document.querySelectorAll("#document tbody tr").length, 4);
});

test("HTML in the file is text", async () => {
  await ready();
  expect("scripts", document.querySelectorAll("#document script").length, 0);
  assert($("#document").textContent.includes("<script>"), "shown as text");
});

test("the outline scrolls to a heading", async () => {
  await ready();
  const link = [...document.querySelectorAll("#outline a")].at(-1);
  const target = document.getElementById(decodeURIComponent(link.hash.slice(1)));
  $("#document").style.height = "200px"; // enough to scroll in any window
  link.click();
  await eventually(() => $("#document").scrollTop > 0);
  assert(target, "heading exists");
});

test("a cancelled dialog keeps the document", async () => {
  await ready();
  await host.answerDialogs({});
  $("#open").click();
  await new Promise((resolve) => setTimeout(resolve, 200));
  expect("name", $("#name").textContent, "Welcome.md");
  expect("no error", $("#error").hidden, true);
});

test("a file that can't be read shows an error and keeps the document", async () => {
  await ready();
  await host.answerDialogs({ paths: [host.platform === "windows" ? "C:/missing/none.md" : "/missing/none.md"] });
  $("#open").click();
  await eventually(() => !$("#error").hidden);
  expect("message", $("#error").textContent, "none.md can't be read as text.");
  expect("name", $("#name").textContent, "Welcome.md");
});

test("the page can call nothing else", async () => {
  expect("code", (await rejects(wings.invoke("fs.readText", { path: "/etc/hosts" }))).code, "forbidden_command");
});
