// Default Content-Security-Policy (#1). Sent by the wings:// scheme handler, so it doesn't apply in
// dev mode, where the dev server serves the page.
const skip = host.devMode && "dev mode: the dev server sends its own headers";

test("blocks eval", async () => {
  // In a later task: Chromium (WebView2) exempts code the host runs via ExecuteScript from the CSP.
  await sleep(0);
  let blocked = false;
  try { eval("1"); } catch { blocked = true; }
  expect("eval blocked", blocked, true);
}, { skip });

test("blocks inline scripts", async () => {
  const script = document.createElement("script");
  script.textContent = "window.inlineRan = true;";
  document.body.append(script);
  await sleep(50);
  expect("inline script ran", window.inlineRan, undefined);
}, { skip });

test("reports violations", async () => {
  const violation = new Promise((resolve) => document.addEventListener("securitypolicyviolation", resolve, { once: true }));
  const script = document.createElement("script");
  script.src = "https://example.com/remote.js";
  document.body.append(script);
  const event = await violation;
  expect("directive", event.effectiveDirective, "script-src-elem");
}, { skip });
