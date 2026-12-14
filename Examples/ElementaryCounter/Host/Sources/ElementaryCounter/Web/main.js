// Loads the Swift frontend (generated into ./app by Scripts/build-elementary-example.sh).
// A separate file, not an inline script, because the Wings CSP blocks inline scripts.
import { init } from "./app/index.js";

const started = performance.now();
document.documentElement.dataset.moduleStart = String(Math.round(started));
await init();
// Milliseconds since navigation start until the Swift app is mounted (same metric as WebJS/app.js).
document.documentElement.dataset.ready = String(Math.round(performance.now()));
document.documentElement.dataset.wasmInitMs = String(Math.round(performance.now() - started));
