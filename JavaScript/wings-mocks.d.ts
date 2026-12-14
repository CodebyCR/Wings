// Types for wings-mocks.js. Pass the generated maps for typed handlers:
//   import type { WingsCommands, WingsEvents } from "./wings";   // wings.d.ts from wings-typegen
//   mockInvoke<WingsCommands>({ counterStats: () => ({ lastCount: 0, changes: 0 }) });

// Constraints over the type's own keys, so generated interfaces (no index signature) fit.
type AnyCommands = Record<string, { args: any; result: any }>;
type CommandMap<C> = { [K in keyof C]: { args: any; result: any } };
type AnyEvents = Record<string, any>;

export type CommandHandlers<C extends CommandMap<C>> = {
  [K in keyof C]?: (args: C[K]["args"]) => C[K]["result"] | Promise<C[K]["result"]>;
};

export interface MockCall {
  kind: "invoke" | "invokeBinary" | "stream";
  name: string;
  args: unknown;
}

/** Answers commands: a map of handlers, or one function for all. Throw { code, message } to reject. */
export function mockInvoke<C extends CommandMap<C> = AnyCommands>(
  commands: CommandHandlers<C> | ((name: string, args: any) => unknown)
): { readonly calls: readonly MockCall[] };

/** Enables wings.emit; handlers play the host's listeners. */
export function mockEvents<E extends object = AnyEvents>(
  handlers?: { [K in keyof E]?: (payload: E[K]) => unknown }
): { readonly emitted: ReadonlyArray<{ [K in keyof E]: { event: K; payload: E[K] } }[keyof E]> };

/** Sends an event as the host would; wings.listen callbacks receive it. */
export function emitFromHost<E extends object = AnyEvents, K extends keyof E & string = keyof E & string>(
  event: K,
  payload: E[K]
): void;

/** Mocked streams started and not yet finished or closed. */
export function openMockStreams(): number;

/** Removes the mock and everything recorded. */
export function clearMocks(): void;
