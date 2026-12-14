// Round trip of N bytes page → Swift → page: binary (wings://ipc) vs. JSON + Base64 (message handler).
// Not part of the default suite. Run: WINGS_PAGE_TESTS=Tests/PageBenchmarks swift run -c release WingsDemo

const bytes = (n) => {
  const a = new Uint8Array(n);
  for (let i = 0; i < n; i++) a[i] = (i * 31 + 7) & 255;
  return a;
};
const toBase64 = (a) => {
  let s = "";
  for (let i = 0; i < a.length; i += 0x8000) s += String.fromCharCode.apply(null, a.subarray(i, i + 0x8000));
  return btoa(s);
};
const fromBase64 = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));

// performance.now() is coarse in WebKit (1 ms), so time a batch of calls and divide.
const median = (values) => values.sort((a, b) => a - b)[Math.floor(values.length / 2)];
const measure = async (calls, fn) => {
  await fn(); // warm-up
  const batches = [];
  for (let batch = 0; batch < 3; batch++) {
    const start = performance.now();
    for (let i = 0; i < calls; i++) await fn();
    batches.push((performance.now() - start) / calls);
  }
  return median(batches);
};
const callsFor = (size) => Math.min(200, Math.max(3, Math.ceil((16 << 20) / size)));

test("binary vs JSON+Base64 round trips", async () => {
  const rows = [];
  for (const size of [16 << 10, 256 << 10, 1 << 20, 8 << 20, 32 << 20]) {
    const input = bytes(size);
    const calls = callsFor(size);
    const binary = await measure(calls, async () => {
      const out = new Uint8Array(await (await wings.invokeBinary("echoBytes", input)).arrayBuffer());
      assert(out.length === size, "binary size");
    });
    const base64 = await measure(calls, async () => {
      const reply = await wings.invoke("echoBase64", { data: toBase64(input) });
      assert(fromBase64(reply.data).length === size, "base64 size");
    });
    const label = size >= 1 << 20 ? `${size >> 20} MB` : `${size >> 10} KB`;
    rows.push({ size: label, binaryMs: +binary.toFixed(2), base64Ms: +base64.toFixed(2),
                speedup: +(base64 / binary).toFixed(1), binaryMBps: +((size / 1048576) / (binary / 1000)).toFixed(0) });
  }
  return rows;
}, { timeout: 120000 });

test("small call latency: invoke vs invokeBinary", async () => {
  const invoke = await measure(500, () => wings.invoke("greet", { name: "x" }));
  const binary = await measure(500, () => wings.invokeBinary("echoBytes", "x"));
  return { invokeMs: +invoke.toFixed(3), invokeBinaryMs: +binary.toFixed(3) };
});
