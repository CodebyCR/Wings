// Injected into every page before it loads. Exposes `window.wings`.
(() => {
  // Main frame only: some webviews (WebView2) inject document-start scripts into iframes too.
  if (window.wings || (window.top ?? window) !== window) return;
  const listeners = new Map();
  // Filled in by the host. Every message carries it; the host refuses messages without it.
  const key = __WINGS_INVOKE_KEY__;
  // How messages reach the host, filled in by the host: "message" (the webview's own message
  // handler with a reply, e.g. WKScriptMessage) or "fetch" (POST wings://ipc/). Same format both ways.
  const transport = __WINGS_TRANSPORT__;
  const handler = window.webkit?.messageHandlers?.wings;

  // Same rule as `EventName` in Swift.
  const validEventName = /^[A-Za-z0-9\-/:_]+$/;
  const checkEventName = (name) => {
    if (typeof name !== "string" || !validEventName.test(name)) {
      throw new TypeError(`Invalid event name ${JSON.stringify(name)}: use only A-Za-z0-9-/:_`);
    }
  };

  // Binary commands always use fetch; messages do with transport "fetch" (see BinaryIPC.swift).
  const fetchIPC = async (url, init) => {
    try {
      return await fetch(url, init);
    } catch (error) {
      throw { code: "no_host", message: `Can't reach the Wings host (${error?.message ?? error}).` };
    }
  };

  /**
   * Sends one message to the host; resolves with `value`, rejects with `{ code, message }`.
   * Over fetch, a plain-text body without custom headers is a "simple" CORS request: no preflight.
   */
  const send = async (message) => {
    if (transport === "message") {
      if (!handler) throw { code: "no_host", message: "Not running inside a Wings host." };
      const parsed = JSON.parse(await handler.postMessage({ ...message, key }));
      if (parsed.ok) return parsed.value;
      throw parsed.error;
    }
    const response = await fetchIPC("wings://ipc/", { method: "POST", body: JSON.stringify({ ...message, key }) });
    if (!response.ok) {
      if (response.headers.get("X-Wings-Error")) throw await response.json();
      throw { code: "ipc_failed", message: `wings://ipc answered ${response.status}` };
    }
    const parsed = await response.json();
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
     * Calls a binary Swift command with raw bytes (Blob, ArrayBuffer, typed array or string) over
     * `wings://ipc/` – no JSON or Base64 around them. Resolves with a `Blob` (its `type` is the
     * content type Swift set), rejects with `{ code, message }` like `invoke`.
     */
    async invokeBinary(name, body = new Uint8Array(0), args = {}) {
      const headers = {
        "X-Wings-Key": key,
        "X-Wings-Arguments": encodeURIComponent(JSON.stringify(args)),
      };
      // WebKit drops Blob bodies on custom schemes (the handler gets 0 bytes), so send its bytes.
      if (body instanceof Blob) {
        if (body.type) headers["Content-Type"] = body.type;
        body = await body.arrayBuffer();
      } else if (!(typeof body === "string" || body instanceof ArrayBuffer || ArrayBuffer.isView(body))) {
        throw new TypeError("invokeBinary: body must be a Blob, ArrayBuffer, typed array or string");
      }
      const response = await fetchIPC(`wings://ipc/${encodeURIComponent(name)}`, { method: "POST", body, headers });
      if (response.ok) return response.blob();
      if (response.headers.get("X-Wings-Error")) throw await response.json();
      throw { code: "ipc_failed", message: `wings://ipc answered ${response.status}` };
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
