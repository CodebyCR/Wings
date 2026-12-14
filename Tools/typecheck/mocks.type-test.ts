// Type tests for wings-mocks.d.ts with the fixture's generated maps (Scripts/check-types.sh).
import { mockInvoke, mockEvents, emitFromHost, clearMocks } from "../../JavaScript/wings-mocks.js";
import type { Note, WingsCommands, WingsEvents } from "./generated/notes.d.ts";

declare const note: Note;

export function correctUse() {
  const mock = mockInvoke<WingsCommands>({
    find: ({ id }) => (id === 1 ? note : null),
    list: async ({ tags }) => tags.map(() => note),
    clear: () => null,
  });
  const events = mockEvents<WingsEvents>({ "notes/saved": (payload) => payload.note.text });
  emitFromHost<WingsEvents>("notes/saved", { note });
  mockInvoke((name, args) => [name, args]); // untyped form still works
  clearMocks();
  return [mock.calls.length, events.emitted.length];
}

export function mistakes() {
  // @ts-expect-error find returns Note | null, not a string
  mockInvoke<WingsCommands>({ find: () => "x" });
  // @ts-expect-error find's args have no `nope`
  mockInvoke<WingsCommands>({ find: ({ nope }) => nope });
  // @ts-expect-error not a command
  mockInvoke<WingsCommands>({ remove: () => null });
  // @ts-expect-error wrong event payload
  emitFromHost<WingsEvents>("notes/saved", { text: "x" });
  // @ts-expect-error unknown event
  emitFromHost<WingsEvents>("notes/deleted", { note });
}
