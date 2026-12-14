// Loads the Swift frontend (generated into ./app by Scripts/build-elementary-example.sh).
// A separate file, not an inline script, because the Wings CSP blocks inline scripts.
import { init } from "./app/index.js";

const started = performance.now();
await init();
document.documentElement.dataset.wasmReady = String(Math.round(performance.now() - started));
