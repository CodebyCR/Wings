// Type tests for wings-plugins.d.ts next to a generated wings.d.ts (Scripts/check-types.sh).
import type { WingsBridge } from "./generated/plugins/wings";
import type { FileEntry } from "./generated/plugins/wings-plugins";

declare const bridge: WingsBridge;

export async function correctUse(): Promise<FileEntry[]> {
  const [path] = await bridge.invoke("dialog.open", { filters: [{ name: "Text", extensions: ["md"] }] });
  if (path !== undefined) await bridge.invoke("fs.writeText", { path, contents: "x" });
  const text: string | null = await bridge.invoke("clipboard.readText");
  await bridge.invoke("notification.show", { title: text ?? "" });
  await bridge.invoke("find", { id: 1 }); // the app's own commands are still there
  return bridge.invoke("fs.list", { path: "$notes" });
}

export async function mistakes() {
  // @ts-expect-error contents is missing
  await bridge.invoke("fs.writeText", { path: "$notes/a" });
  // @ts-expect-error not a style
  await bridge.invoke("dialog.message", { title: "x", style: "fatal" });
  // @ts-expect-error not a command
  await bridge.invoke("fs.nope", {});
}
