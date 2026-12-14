// Injected into every page before it loads. Exposes `window.wings`.
(() => {
  if (window.wings) return;
  const listeners = new Map();
  const handler = window.webkit?.messageHandlers?.wings;
  // Filled in by the host. Every invoke carries it; the host refuses calls without it.
  const key = __WINGS_INVOKE_KEY__;

  window.wings = Object.freeze({
    /** Calls a Swift command. Resolves with its result, rejects with `{ code, message }`. */
    async invoke(name, args = {}) {
      if (!handler) throw { code: "no_host", message: "Not running inside a Wings host." };
      const reply = await handler.postMessage({ command: name, arguments: JSON.stringify(args), key });
      const parsed = JSON.parse(reply);
      if (parsed.ok) return parsed.value;
      throw parsed.error;
    },

    /** Listens to events emitted from Swift. Returns a function that removes the listener. */
    listen(event, callback) {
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
