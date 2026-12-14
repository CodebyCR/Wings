// Type tests for the fixture's generated wings.d.ts: lines marked @ts-expect-error must fail,
// everything else must compile. Run by Scripts/check-types.sh.
import type { Note, Priority, Renamed } from "./generated/notes.d.ts";

async function correctUse() {
  const note: Note = await wings.invoke("add", { text: "hi", priority: "urgent", due: null });
  const notes: Note[] = await wings.invoke("list", { tags: ["a"] });
  const found: Note | null = await wings.invoke("find", { id: 1 });
  const renamed: Renamed = await wings.invoke("rename", { renamed: { public_name: "x" } });
  const nothing: null = await wings.invoke("clear");
  await wings.invoke("add", { text: "no due date", priority: "low" }); // optional parameter may be left out
  const priority: Priority = note.priority;
  const due: number | null | undefined = note.due; // Date encodes as a number
  const attachment: string | undefined = note.attachments["a.png"]; // Data encodes as base64
  const level: 1 | 2 = note.level;
  const stop = wings.listen("notes/saved", (event) => event.note.text.toUpperCase());
  stop();
  await wings.emit("notes/saved", { note });
  return [notes, found, renamed, nothing, priority, due, attachment, level];
}

async function mistakes(note: Note) {
  // @ts-expect-error unknown command
  await wings.invoke("remove", { id: 1 });
  // @ts-expect-error missing required argument
  await wings.invoke("find");
  // @ts-expect-error wrong argument type
  await wings.invoke("find", { id: "1" });
  // @ts-expect-error not a Priority
  await wings.invoke("add", { text: "x", priority: "high" });
  // @ts-expect-error the JSON key is public_name (CodingKeys), not internalName
  await wings.invoke("rename", { renamed: { internalName: "x" } });
  // @ts-expect-error computed properties aren't encoded
  note.computed;
  // @ts-expect-error static properties aren't encoded
  note.maxLength;
  // @ts-expect-error wrong event payload
  await wings.emit("notes/saved", { text: "x" });
  // @ts-expect-error result is a Note, not a string
  const text: string = await wings.invoke("add", { text: "x", priority: "low" });
  return text;
}

export { correctUse, mistakes };
