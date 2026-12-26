// How long each engine takes for each place, as shown in the window. Use a release build:
//   WINGS_PAGE_TESTS=Tests/PageBenchmarks swift run -c release Fractals
const choose = async (id, value) => {
  const select = document.getElementById(id);
  select.value = value;
  select.dispatchEvent(new Event("input", { bubbles: true }));
  await sleep(100);
  await eventually(() => document.getElementById("times").dataset.state === "done", { timeout: 60000 });
};

for (const place of ["Mandelbrot set", "Seahorse valley", "Double spiral", "Julia: dragon", "Julia: rabbit"]) {
  test(place, async () => {
    await eventually(() => document.getElementById("place"));
    await choose("place", place);
    const runs = {};
    for (let run = 0; run < 5; run++) {
      for (const engine of ["Native, 1 core", "Native, all cores", "WebAssembly"]) {
        await choose("engine", engine);
        const times = document.getElementById("times").textContent.split(" · ").map((entry) => entry.split(": "));
        (runs[engine] ??= []).push(parseFloat(times.find(([name]) => name === engine)[1]));
      }
    }
    const { width, height } = document.getElementById("picture");
    const medians = Object.fromEntries(Object.entries(runs).map(([engine, ms]) => [engine, ms.sort((a, b) => a - b)[2]]));
    return { ...medians, size: `${width}×${height}` };
  }, { timeout: 120000 });
}
