const $ = (id) => document.getElementById(id);
wings.listen("tick", (time) => { $("clock").textContent = time; });
wings.listen("ping-window", (message) => { $("ping").textContent = message; });
wings.listen("menu:hello", () => { $("menu-event").textContent = "received"; });
