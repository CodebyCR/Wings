// Startup of one fresh app (#10): navigation start → mounted, and module start → mounted.
test("startup", async () => {
  await eventually(() => document.documentElement.dataset.ready !== undefined && document.getElementById("count"), { timeout: 15000 });
  const d = document.documentElement.dataset;
  // readyMs includes the time before our module runs (WebKit process start, page load), which varies
  // with the system (about 2 or 40 ms); appMs is only the frontend: module start → mounted.
  return { readyMs: Number(d.ready), appMs: Number(d.ready) - Number(d.moduleStart) };
}, { timeout: 20000 });
