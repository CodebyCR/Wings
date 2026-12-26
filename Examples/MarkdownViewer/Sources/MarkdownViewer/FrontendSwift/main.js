// Loads the Swift frontend. A file, not an inline script: the Wings CSP blocks inline scripts.
import { init } from "./app/index.js";

await init();
