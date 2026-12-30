// A real notification. Windows only: macOS takes them from a bundled app alone and asks the user first, and a
// Linux test machine has no notification service.

const windowsOnly = { skip: host.platform === "windows" ? undefined : "only Windows shows one without asking or setup" };

test("shows a notification with markup characters as text", async () => {
  expect("shown", await wings.invoke("notification.show", { title: "Wings <&> \"test\"", body: "</text> 🪽" }), true);
}, windowsOnly);
