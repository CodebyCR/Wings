// Compares the JavaScript page with the Swift page (Scripts/measure-viewer.sh runs it for both).
const frame = () => new Promise((resolve) => requestAnimationFrame(resolve));

/** A rendered document like the host sends it, with `sections` headings. */
const makeDocument = (sections, title) => {
  const headings = [], html = [];
  for (let i = 0; i < sections; i++) {
    const text = `${title} ${i}`;
    headings.push({ id: `${title}-${i}`, level: 1 + (i % 3), text });
    html.push(`<h2 id="${title}-${i}">${text}</h2><p>${"Lorem ipsum <em>dolor</em> sit amet. ".repeat(20)}</p>`);
  }
  return { name: "large.md", html: html.join("\n"), headings };
};

test("viewer", async () => {
  await eventually(() => performance.getEntriesByName("first document").length > 0, { timeout: 20000 });
  const startupMs = Math.round(performance.getEntriesByName("first document")[0].startTime);
  const result = { startupMs };
  for (const sections of [20, 1000]) {
    const times = [];
    for (let run = 0; run < 9; run++) {
      const title = `s${sections}r${run}`;
      const document_ = makeDocument(sections, title);
      await frame();
      const start = performance.now();
      wings._emit("documentChanged", { document: document_ });
      // Until document and outline are in the page and laid out.
      while (document.querySelector("#outline a:last-child")?.textContent !== `${title} ${sections - 1}`
        || !document.getElementById(`${title}-0`)) await sleep(0);
      void document.body.offsetHeight + document.getElementById("document").scrollHeight;
      times.push(performance.now() - start);
    }
    times.sort((a, b) => a - b);
    result[`update${sections}Ms`] = Math.round(times[4] * 10) / 10;
  }
  result.kilobytes = Math.round(makeDocument(1000, "x").html.length / 1024);
  return result;
}, { timeout: 60000 });
