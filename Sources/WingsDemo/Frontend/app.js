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
