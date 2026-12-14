// Injected into every page before it loads. Exposes `window.wings`.
(() => {
  if (window.wings) return;
  const listeners = new Map();
  const handler = window.webkit?.messageHandlers?.wings;
  // Filled in by the host. Every message carries it; the host refuses messages without it.
  const key = __WINGS_INVOKE_KEY__;

  // Same rule as `EventName` in Swift.
  const validEventName = /^[A-Za-z0-9\-/:_]+$/;
  const checkEventName = (name) => {
    if (typeof name !== "string" || !validEventName.test(name)) {
      throw new TypeError(`Invalid event name ${JSON.stringify(name)}: use only A-Za-z0-9-/:_`);
    }
  };

  /** Sends one message to the host; resolves with `value`, rejects with `{ code, message }`. */
  const send = async (message) => {
    if (!handler) throw { code: "no_host", message: "Not running inside a Wings host." };
    const parsed = JSON.parse(await handler.postMessage({ ...message, key }));
    if (parsed.ok) return parsed.value;
    throw parsed.error;
  };

  // Streams the page dropped without finishing (no `break`/`return()`) are closed when collected.
  const abandoned = new FinalizationRegistry((id) => {
    send({ kind: "stream.cancel", stream: id }).catch(() => {});
  });

  window.wings = Object.freeze({
    /** Calls a Swift command. Resolves with its result, rejects with `{ code, message }`. */
    invoke(name, args = {}) {
      return send({ command: name, arguments: JSON.stringify(args) });
    },

    /**
     * Iterates a Swift stream command: `for await (const value of wings.stream(name, args))`.
     * Each `next()` fetches one element. Leaving the loop (`break`, `return`, an exception) cancels
     * the sequence in Swift. Rejects with `{ code, message }` like `invoke`.
     */
    stream(name, args = {}) {
      let id = null;
      let done = false;
      let queue = Promise.resolve(); // one request at a time, in order

      const finish = (iterator) => {
        done = true;
        abandoned.unregister(iterator);
      };

      const iterator = {
        next() {
          const step = queue.then(async () => {
            if (done) return { done: true, value: undefined };
            try {
              if (id === null) {
                id = (await send({ kind: "stream.open", command: name, arguments: JSON.stringify(args) })).id;
                abandoned.register(iterator, id, iterator);
              }
              const result = await send({ kind: "stream.next", stream: id });
              if (result.done) finish(iterator);
              return result.done ? { done: true, value: undefined } : { done: false, value: result.value };
            } catch (error) {
              finish(iterator);
              throw error;
            }
          });
          queue = step.catch(() => {});
          return step;
        },

        async return(value) {
          if (!done) {
            finish(iterator);
            if (id !== null) await send({ kind: "stream.cancel", stream: id }).catch(() => {});
          }
          return { done: true, value };
        },

        [Symbol.asyncIterator]() {
          return iterator;
        },
      };
      return iterator;
    },

    /**
     * Sends an event to Swift listeners (`app.events.listen(name) { … }`). Resolves once they
     * have run; rejects with `{ code, message }`, e.g. when the payload doesn't decode.
     */
    async emit(event, payload = null) {
      checkEventName(event);
      await send({ kind: "emit", command: event, arguments: JSON.stringify(payload ?? null) });
    },

    /** Listens to events emitted from Swift. Returns a function that removes the listener. */
    listen(event, callback) {
      checkEventName(event);
      if (!listeners.has(event)) listeners.set(event, new Set());
      listeners.get(event).add(callback);
      return () => listeners.get(event)?.delete(callback);
    },

    /** Called by the host; not meant for app code. */
    _emit(event, payload) {
      for (const callback of listeners.get(event) ?? []) {
        try { callback(payload); } catch (error) { console.error(error); }
      }
    },
  });
})();
