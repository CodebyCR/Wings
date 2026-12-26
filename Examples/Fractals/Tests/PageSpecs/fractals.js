// Runs in the real webview: WINGS_SELFTEST=1 swift run Fractals (after building the page)
const $ = (selector) => document.querySelector(selector);
const done = () => eventually(() => $("#times")?.dataset.state === "done", { timeout: 60000 });
/** Picks a value like a user and waits for the new picture. */
const choose = async (id, value) => {
  const select = document.getElementById(id);
  select.value = value;
  select.dispatchEvent(new Event("input", { bubbles: true }));
  select.dispatchEvent(new Event("change", { bubbles: true }));
  await sleep(100);
  await done();
};
const pixels = () => {
  const { width, height } = $("#picture");
  return new Uint32Array($("#picture").getContext("2d").getImageData(0, 0, width, height).data.buffer);
};
const differing = (a, b) => a.reduce((count, pixel, i) => count + (pixel !== b[i] ? 1 : 0), 0) / a.length;
const slow = { timeout: 120000 };

test("shows the Mandelbrot set, computed in the page", async () => {
  await done();
  assert($("#times").textContent.startsWith("WebAssembly: "), $("#times").textContent);
  expect("fills the canvas", $("#picture").width, Math.floor($("#picture").clientWidth * devicePixelRatio));
  assert(new Set(pixels()).size > 100, "many colors");
  const { width, height } = $("#picture");
  expect("the middle is inside the set", pixels()[Math.floor(height / 2) * width + Math.floor(width / 2)], 0xff000000);
}, slow);

test("every engine draws the same picture", async () => {
  await done();
  const here = pixels();
  for (const engine of ["Native, 1 core", "Native, all cores"]) {
    await choose("engine", engine);
    // The logarithm behind the colors comes from different C libraries: allow a few off-by-one colors.
    const share = differing(here, pixels());
    assert(share < 0.001, `${engine}: ${share * 100} % of the pixels differ`);
  }
  expect("all times", $("#times").textContent.split(" · ").length, 3);
  expect("no error", $("#error").textContent, "");
  await choose("engine", "WebAssembly");
}, slow);

test("place, zoom, wheel and drag change the picture", async () => {
  await done();
  let before = pixels();
  const changes = async (what, action) => {
    await action();
    await sleep(100);
    await done();
    const after = pixels();
    assert(differing(before, after) > 0.05, `${what} changed the picture`);
    before = after;
  };
  await changes("place", () => choose("place", "Julia: dragon"));
  await changes("button", () => $("#zoom-in").click());
  await changes("wheel", () => $("#picture").dispatchEvent(new WheelEvent("wheel", { deltaY: -50, clientX: 200, clientY: 200, cancelable: true })));
  await changes("drag", () => $("#picture").dispatchEvent(new MouseEvent("mousemove", { buttons: 1, movementX: 80, movementY: 40, bubbles: true })));
  await changes("reset", () => $("#reset").click());
}, slow);

test("the page may only ask for pictures of a sensible size", async () => {
  const picture = { region: { center: { x: 0, y: 0 }, span: 1 }, iterations: 10, palette: "Ocean", width: 100000, height: 100000 };
  expect("too large", (await rejects(wings.invokeBinary("renderFractal", undefined, { picture, allCores: true }))).code, "invalid_picture");
  expect("nothing else", (await rejects(wings.invoke("fs.readText", { path: "/etc/hosts" }))).code, "forbidden_command");
});
