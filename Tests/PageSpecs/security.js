// Bridge security (#1, #22): invoke key, frames, navigation.

const raw = window.webkit.messageHandlers.wings;
const call = async (handler, body) => JSON.parse(await handler.postMessage(body)).error?.code ?? "ok";

test("refuses calls without the invoke key", async () => {
  expect("no key", await call(raw, { command: "greet", arguments: "{}" }), "invalid_invoke_key");
  expect("wrong key", await call(raw, { command: "greet", arguments: "{}", key: "guess" }), "invalid_invoke_key");
});

test("refuses calls from an iframe", async () => {
  const frame = document.createElement("iframe");
  document.body.append(frame);
  expect("no bridge in iframes", frame.contentWindow.wings, undefined);
  const handler = frame.contentWindow.webkit?.messageHandlers?.wings;
  if (handler) expect("iframe invoke", await call(handler, { command: "greet", arguments: "{}" }), "forbidden_frame");
  frame.remove();
});

test("doesn't load foreign pages in an iframe", async () => {
  const frame = document.createElement("iframe");
  frame.src = "https://example.com/";
  document.body.append(frame);
  await sleep(500);
  // Still readable means still our (empty) origin, not example.com.
  expect("iframe location", frame.contentWindow.location.href, "about:blank");
  frame.remove();
});

test("hands web links to the browser and stays", async () => {
  const origin = location.origin;
  location.href = "https://example.com/page-test";
  await eventually(async () => (await host.openedExternally()).includes("https://example.com/page-test"));

  const link = Object.assign(document.createElement("a"), { href: "https://example.org/popup", target: "_blank" });
  document.body.append(link);
  link.click();
  await eventually(async () => (await host.openedExternally()).includes("https://example.org/popup"));

  location.href = "file:///etc/hosts";
  await sleep(300);
  expect("origin", location.origin, origin);
  expect("nothing else opened", (await host.openedExternally()).length, 2);
});
