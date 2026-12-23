// Files over wings://app: ranges, which media elements use to load and seek.

const get = (range) => fetch("/style.css", { headers: { Range: range } });

test("serves parts of a file", async () => {
  if (host.devMode) return; // the dev server answers there
  const whole = await (await fetch("/style.css")).text();
  const part = await get("bytes=2-5");
  expect("status", part.status, 206);
  expect("range", part.headers.get("Content-Range"), `bytes 2-5/${new TextEncoder().encode(whole).length}`);
  expect("body", await part.text(), whole.slice(2, 6));
});

test("refuses a range behind the end", async () => {
  if (host.devMode) return;
  expect("status", (await get("bytes=99999999-")).status, 416);
});
