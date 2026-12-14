// Binary commands over wings://ipc (#4): raw bytes, no JSON/Base64.

const bytes = (n) => {
  const a = new Uint8Array(n);
  for (let i = 0; i < n; i++) a[i] = (i * 31 + 7) & 255;
  return a;
};
const read = async (blob) => new Uint8Array(await blob.arrayBuffer());
const same = (a, b) => a.length === b.length && a.every((v, i) => v === b[i]);
const hex = (a) => Array.from(a, (b) => b.toString(16).padStart(2, "0")).join("");

test("echoes every body type byte for byte", async () => {
  const input = bytes(4096);
  for (const [label, body, expected] of [
    ["Uint8Array", input, input],
    ["ArrayBuffer", input.buffer, input],
    ["DataView", new DataView(input.buffer), input],
    ["Blob", new Blob([input]), input],
    ["string (UTF-8)", "héllo 🪽", new TextEncoder().encode("héllo 🪽")],
    ["empty", new Uint8Array(0), new Uint8Array(0)],
  ]) {
    const out = await read(await wings.invokeBinary("echoBytes", body));
    assert(same(out, expected), `${label}: ${out.length} bytes back, expected ${expected.length}`);
  }
});

test("carries large payloads (32 MB)", async () => {
  const input = bytes(32 << 20);
  const out = await read(await wings.invokeBinary("echoBytes", input));
  assert(same(out, input), `got ${out.length} bytes`);
}, { timeout: 30000 });

test("hashes in Swift", async () => {
  const digest = await read(await wings.invokeBinary("sha256", "abc"));
  expect("sha256(abc)", hex(digest), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
});

// The demo has no image library on Windows yet (board card).
const noImages = host.platform === "windows" && "no image library in the demo on Windows yet";

test("processes an image and returns its content type", async () => {
  const canvas = Object.assign(document.createElement("canvas"), { width: 800, height: 400 });
  const context = canvas.getContext("2d");
  context.fillStyle = "rgb(200, 30, 30)";
  context.fillRect(0, 0, 800, 400);
  const png = await new Promise((resolve) => canvas.toBlob(resolve, "image/png"));

  const result = await wings.invokeBinary("grayscale", png, { maxSize: 100 });
  expect("type", result.type, "image/png");
  const image = await createImageBitmap(result);
  expect("width", image.width, 100);
  expect("height", image.height, 50);
  const pixel = (() => {
    const c = Object.assign(document.createElement("canvas"), { width: 1, height: 1 }).getContext("2d");
    c.drawImage(image, 0, 0);
    return c.getImageData(0, 0, 1, 1).data;
  })();
  assert(pixel[0] === pixel[1] && pixel[1] === pixel[2], `not gray: ${Array.from(pixel)}`);
}, { skip: noImages });

test("reports errors with codes", async () => {
  expect("unknown", (await rejects(wings.invokeBinary("nope", "x"))).code, "unknown_command");
  expect("bad args", (await rejects(wings.invokeBinary("grayscale", "x", { maxSize: "big" }))).code, "invalid_arguments");
  if (!noImages) expect("command error", (await rejects(wings.invokeBinary("grayscale", "not an image"))).code, "not_an_image");
  // JSON commands and binary commands are separate.
  expect("json command", (await rejects(wings.invokeBinary("greet", "x"))).code, "unknown_command");
  const wrongBody = await rejects(wings.invokeBinary("echoBytes", { not: "bytes" }));
  assert(wrongBody instanceof TypeError, "a plain object body is a TypeError");
});

test("refuses requests without the invoke key", async () => {
  for (const headers of [{}, { "X-Wings-Key": "guess" }]) {
    const response = await fetch("wings://ipc/echoBytes", { method: "POST", body: "x", headers });
    expect("status", response.status, 403);
    expect("code", (await response.json()).code, "invalid_invoke_key");
  }
});
