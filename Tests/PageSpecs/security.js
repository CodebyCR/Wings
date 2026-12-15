// Bridge security (#1, #22): invoke key, frames, navigation.

// The message handler exists only with the "message" transport (macOS default); the fetch
// endpoint is always there (binary commands, and messages with WINGS_TRANSPORT=fetch).
const raw = window.webkit?.messageHandlers?.wings;
const call = async (handler, body) => JSON.parse(await handler.postMessage(body)).error?.code ?? "ok";
const post = async (fetcher, body) => {
  const response = await fetcher("wings://ipc/", { method: "POST", body: JSON.stringify(body) });
  const json = await response.json(); // a reply { ok, error } or, refused before dispatch, { code, message }
  return json.error?.code ?? json.code ?? (response.ok ? "ok" : response.status);
};

test("refuses calls without the invoke key", async () => {
  if (raw) {
    expect("no key", await call(raw, { command: "greet", arguments: "{}" }), "invalid_invoke_key");
    expect("wrong key", await call(raw, { command: "greet", arguments: "{}", key: "guess" }), "invalid_invoke_key");
  }
  expect("fetch, no key", await post(fetch, { command: "greet", arguments: "{}" }), "invalid_invoke_key");
  expect("fetch, wrong key", await post(fetch, { command: "greet", arguments: "{}", key: "guess" }), "invalid_invoke_key");
  expect("fetch, not a message", await post(fetch, "hello"), "malformed_message");
});

test("refuses calls from an iframe", async () => {
  const frame = document.createElement("iframe");
  document.body.append(frame);
  expect("no bridge in iframes", frame.contentWindow.wings, undefined);
  const handler = frame.contentWindow.webkit?.messageHandlers?.wings;
  if (handler) expect("iframe invoke", await call(handler, { command: "greet", arguments: "{}" }), "forbidden_frame");
  // Without the key (only the main frame's bridge has it) a fetch from the iframe gets nowhere.
  expect("iframe fetch", await post(frame.contentWindow.fetch.bind(frame.contentWindow), { command: "greet", arguments: "{}" }), "invalid_invoke_key");
  frame.remove();
});

test("doesn't load foreign pages in an iframe", async () => {
  const frame = document.createElement("iframe");
  frame.src = "https://example.com/";
  document.body.append(frame);
  await sleep(500);
  if (host.platform === "windows") {
    // WebView2 shows Chromium's error page in a frame whose navigation the host cancelled; that page
    // has an origin of its own, so only "not readable and not opened anywhere" can be checked here.
    // (The cancelled decision itself is covered by NavigationPolicyTests.)
    expect("not handed to the browser", (await host.openedExternally()).includes("https://example.com/"), false);
  } else {
    // Still readable means still our (empty) origin, not example.com.
    expect("iframe location", frame.contentWindow.location.href, "about:blank");
  }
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

test("the demo's web link opens in the browser", async () => {
  const origin = location.origin;
  document.getElementById("web-link").click();
  await eventually(async () => (await host.openedExternally()).includes("https://www.swift.org/"));
  expect("stays", location.origin, origin);
});
