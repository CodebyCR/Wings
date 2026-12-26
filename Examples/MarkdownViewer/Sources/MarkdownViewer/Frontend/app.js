// @ts-check – checked against wings.d.ts (`wings types` regenerates it from MarkdownViewerShared).
/// <reference path="./wings.d.ts" />
/// <reference path="./menu-events.d.ts" />

const byId = (/** @type {string} */ id) => /** @type {HTMLElement} */ (document.getElementById(id));

/** @param {import("./wings.d.ts").RenderedDocument} doc */
function show(doc) {
  byId("name").textContent = doc.name;
  byId("error").hidden = true;
  byId("document").innerHTML = doc.html; // escaped by the host (HTMLRenderer)
  byId("outline").replaceChildren(...doc.headings.map((heading) => {
    const link = document.createElement("a");
    link.href = `#${encodeURIComponent(heading.id)}`;
    link.textContent = heading.text;
    link.dataset.level = String(heading.level);
    return link;
  }));
}

async function open() {
  try {
    const doc = await wings.invoke("openDocument");
    if (!doc) return; // cancelled
    show(doc);
    byId("document").scrollTop = 0;
  } catch (e) {
    byId("error").textContent = /** @type {{ message: string }} */ (e).message;
    byId("error").hidden = false;
  }
}

byId("open").addEventListener("click", open);
wings.listen("menu:open", open);
wings.listen("documentChanged", ({ document }) => show(document)); // keeps the scroll position
show(await wings.invoke("currentDocument"));
performance.mark("first document"); // for Tests/PageBenchmarks

export {}; // a module, so the top-level await above is allowed
