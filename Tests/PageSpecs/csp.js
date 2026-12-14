// Default Content-Security-Policy (#1).

test("blocks eval", () => {
  let blocked = false;
  try { eval("1"); } catch { blocked = true; }
  expect("eval blocked", blocked, true);
});

test("blocks inline scripts", async () => {
  const script = document.createElement("script");
  script.textContent = "window.inlineRan = true;";
  document.body.append(script);
  await sleep(50);
  expect("inline script ran", window.inlineRan, undefined);
});

test("reports violations", async () => {
  const violation = new Promise((resolve) => document.addEventListener("securitypolicyviolation", resolve, { once: true }));
  const script = document.createElement("script");
  script.src = "https://example.com/remote.js";
  document.body.append(script);
  const event = await violation;
  expect("directive", event.effectiveDirective, "script-src-elem");
});
