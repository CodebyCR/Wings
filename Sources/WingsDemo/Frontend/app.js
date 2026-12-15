const $ = (id) => document.getElementById(id);

$("greet").addEventListener("submit", async (event) => {
  event.preventDefault();
  $("greeting").textContent = await wings.invoke("greet", { name: $("name").value });
});

$("info").addEventListener("click", async () => {
  const info = await wings.invoke("systemInfo");
  $("system").textContent = JSON.stringify(info, null, 2);
});

$("missing").addEventListener("click", async () => {
  try {
    await wings.invoke("doesNotExist");
  } catch (error) {
    $("error").textContent = `${error.code}: ${error.message}`;
  }
});

wings.listen("tick", (time) => { $("clock").textContent = time; });

wings.listen("pong", (pong) => { $("pong").textContent = `${pong.message} (${pong.count})`; });
$("ping").addEventListener("click", () => wings.emit("ping", { message: "hello swift", count: 1 }));

// One countdown at a time: a second click while it runs would interleave two streams in one output.
$("countdown").addEventListener("click", async () => {
  $("countdown").disabled = true;
  $("count").textContent = "";
  try {
    for await (const number of wings.stream("countdown", { from: 5, intervalMs: 400 })) {
      $("count").textContent += `${number} `;
    }
    $("count").textContent += "🚀";
  } catch (error) {
    $("count").textContent += `✘ ${error.message}`;
  } finally {
    $("countdown").disabled = false;
  }
});

$("open-second").addEventListener("click", () =>
  wings.invoke("openWindow", { label: "second", path: "/second.html", title: "Second window", minWidth: 320, minHeight: 220, titleBar: "transparent" }));

wings.listen("menu:hello", () => { $("menu-event").textContent = `received at ${new Date().toLocaleTimeString()}`; });
