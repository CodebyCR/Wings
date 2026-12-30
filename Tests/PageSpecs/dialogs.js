// The real native dialogs, which all other specs replace with canned answers. Only Windows can close them from
// outside; its dialogs call back on their own threads, where a wrong actor isolation crashes the app (#71).

const windowsOnly = { skip: host.platform === "windows" ? undefined : "only Windows dialogs can be closed by a test", timeout: 20000 };

/** Opens a native dialog through `command` and presses OK or Cancel until it has answered. */
const answer = async (command, args, ok) => {
  await host.answerDialogs({ native: true });
  let done = false;
  const result = wings.invoke(command, args).finally(() => (done = true));
  let pressed = false;
  // A dialog that is still being set up ignores the button, so keep pressing.
  while (!done) {
    await sleep(250);
    if (!done) pressed = (await host.closeDialog(ok)) || pressed;
  }
  const value = await result;
  assert(pressed, `${command} answered without a dialog: ${JSON.stringify(value)}`);
  return value;
};

test("a cancelled open dialog gives nothing", async () => {
  expect("paths", (await answer("dialog.open", {}, false)).length, 0);
}, windowsOnly);

test("a confirmed save dialog gives the path", async () => {
  const path = await answer("dialog.save", { suggestedName: "wings-dialog-test.txt" }, true);
  assert(path?.endsWith("wings-dialog-test.txt"), `path: ${path}`);
}, windowsOnly);

test("a message is confirmed", async () => {
  expect("ok", await answer("dialog.message", { title: "Wings" }, true), true);
}, windowsOnly);

test("a question can be answered both ways", async () => {
  expect("ok", await answer("dialog.confirm", { title: "Wings" }, true), true);
  expect("cancel", await answer("dialog.confirm", { title: "Wings" }, false), false);
}, windowsOnly);
