// wings-mocks.js – test a Wings frontend without a Wings host (after Tauri's mocks.ts, #26).
// Installs a `wings` object on globalThis that behaves like the bridge (wings-bridge.js): same
// methods, same error shapes ({ code, message }), same event-name rule, and arguments and results
// go through JSON like on the real bridge, so what doesn't survive JSON fails in tests too.
//
//   import { mockInvoke, mockEvents, emitFromHost, clearMocks } from "./wings-mocks.js";
//   mockInvoke({ counterStats: () => ({ lastCount: 0, changes: 0 }) });
//   const events = mockEvents({ counterChanged: (payload) => {/* the "host" listener */} });
//   … run the frontend, click things …
//   events.emitted  // [{ event: "counterChanged", payload: { count: 1 } }]
//   emitFromHost("counterReset", { previousCount: 1 });  // reaches wings.listen callbacks
//   clearMocks();

const validEventName = /^[A-Za-z0-9\-/:_]+$/;
const checkEventName = (name) => {
  if (typeof name !== "string" || !validEventName.test(name)) {
    throw new TypeError(`Invalid event name ${JSON.stringify(name)}: use only A-Za-z0-9-/:_`);
  }
};

/** Like the host's JSON encoding: undefined → null at the top level, functions and the like vanish. */
const throughJSON = (value) => {
  const text = JSON.stringify(value);
  return text === undefined ? null : JSON.parse(text);
};

/** Errors the way the host reports them: { code, message }. */
const toWingsError = (error) => {
  if (error && typeof error === "object" && typeof error.code === "string") {
    return { code: error.code, message: String(error.message ?? "") };
  }
  return { code: "command_failed", message: error instanceof Error ? error.message : String(error) };
};

let state = null;

const freshState = () => ({
  commands: null,      // function (name, args) or { name: handler }
  calls: [],           // every invoke/invokeBinary/stream: { kind, name, args }
  listeners: new Map(),
  events: null,        // set by mockEvents()
  openStreams: 0,
});

const findHandler = (name) => {
  const commands = state.commands;
  if (typeof commands === "function") return (args) => commands(name, args);
  if (commands && Object.prototype.hasOwnProperty.call(commands, name)) return commands[name];
  return null;
};

const run = async (kind, name, args) => {
  state.calls.push({ kind, name, args });
  const handler = findHandler(name);
  if (!handler) throw { code: "unknown_command", message: `No command named '${name}' is mocked.` };
  try {
    return await handler(args);
  } catch (error) {
    throw toWingsError(error);
  }
};

const createBridge = () => Object.freeze({
  /** Like wings.invoke: the handler gets the arguments after a JSON round trip; so does its result. */
  async invoke(name, args = {}) {
    return throughJSON(await run("invoke", name, throughJSON(args)));
  },

  /** Like wings.invokeBinary: the handler gets { body: Uint8Array, contentType, args }, may return
   *  a Blob, ArrayBuffer, typed array or string; resolves with a Blob. */
  async invokeBinary(name, body = new Uint8Array(0), args = {}) {
    let bytes;
    let contentType = "application/octet-stream";
    if (body instanceof Blob) {
      contentType = body.type || contentType;
      bytes = new Uint8Array(await body.arrayBuffer());
    } else if (typeof body === "string") {
      bytes = new TextEncoder().encode(body);
    } else if (body instanceof ArrayBuffer) {
      bytes = new Uint8Array(body);
    } else if (ArrayBuffer.isView(body)) {
      bytes = new Uint8Array(body.buffer, body.byteOffset, body.byteLength);
    } else {
      throw new TypeError("invokeBinary: body must be a Blob, ArrayBuffer, typed array or string");
    }
    const result = await run("invokeBinary", name, { body: bytes, contentType, args: throughJSON(args) });
    return result instanceof Blob ? result : new Blob(result === undefined || result === null ? [] : [result]);
  },

  /** Like wings.stream: the handler returns an array, an iterable or an async iterable. */
  stream(name, args = {}) {
    let source = null;
    let done = false;
    const close = () => {
      if (!done) { done = true; if (source) state.openStreams -= 1; }
    };
    const iterator = {
      async next() {
        if (done) return { done: true, value: undefined };
        try {
          if (!source) {
            const produced = await run("stream", name, throughJSON(args));
            source = produced?.[Symbol.asyncIterator]?.() ?? produced?.[Symbol.iterator]?.();
            if (!source) throw { code: "command_failed", message: `Mocked stream '${name}' must return an (async) iterable.` };
            state.openStreams += 1;
          }
          const step = await source.next();
          if (step.done) { close(); return { done: true, value: undefined }; }
          return { done: false, value: throughJSON(step.value) };
        } catch (error) {
          close();
          throw toWingsError(error);
        }
      },
      async return(value) {
        if (source && !done) await source.return?.();
        close();
        return { done: true, value };
      },
      [Symbol.asyncIterator]() { return iterator; },
    };
    return iterator;
  },

  /** Like wings.emit: recorded by mockEvents(); its handlers play the host's listeners. */
  async emit(event, payload = null) {
    checkEventName(event);
    if (!state.events) throw { code: "no_host", message: "Events aren't mocked: call mockEvents() first." };
    const json = throughJSON(payload ?? null);
    state.events.emitted.push({ event, payload: json });
    const hostListener = state.events.handlers[event];
    if (hostListener) {
      try { await hostListener(json); } catch (error) { throw toWingsError(error); }
    }
  },

  listen(event, callback) {
    checkEventName(event);
    if (!state.listeners.has(event)) state.listeners.set(event, new Set());
    state.listeners.get(event).add(callback);
    return () => state.listeners.get(event)?.delete(callback);
  },

  _emit(event, payload) {
    for (const callback of state.listeners.get(event) ?? []) {
      try { callback(payload); } catch (error) { console.error(error); }
    }
  },
});

const install = () => {
  if (!state) {
    state = freshState();
    globalThis.wings = createBridge();
  }
  return state;
};

/**
 * Answers commands. Either one function `(name, args) => result` or an object `{ name: (args) => result }`.
 * Results may be promises. Throw `{ code, message }` (or an Error, reported as command_failed) to reject.
 * Returns `{ calls }` – every invoke/invokeBinary/stream with its arguments, in order.
 */
export function mockInvoke(commands) {
  const current = install();
  current.commands = commands;
  return { get calls() { return current.calls; } };
}

/**
 * Enables wings.emit; `handlers` (optional) play the host's listeners: `{ eventName: (payload) => … }`.
 * Returns `{ emitted }` – every event the frontend sent, in order.
 */
export function mockEvents(handlers = {}) {
  const current = install();
  current.events = { handlers, emitted: [] };
  return { get emitted() { return current.events.emitted; } };
}

/** Sends an event as the host would (`app.emit` in Swift): every wings.listen callback gets it. */
export function emitFromHost(event, payload = null) {
  checkEventName(event);
  install();
  globalThis.wings._emit(event, throughJSON(payload));
}

/** Number of mocked streams that were started and haven't ended or been closed. */
export function openMockStreams() {
  return state ? state.openStreams : 0;
}

/** Removes the mock (`globalThis.wings`) and everything recorded. */
export function clearMocks() {
  state = null;
  delete globalThis.wings;
}
