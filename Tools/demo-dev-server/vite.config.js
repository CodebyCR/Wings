// Serves Sources/WingsDemo/Frontend with hot reload. Start it, then run the demo against it:
//   npm run dev                                          (here)
//   WINGS_DEV_URL=http://localhost:5173 swift run WingsDemo   (repo root)
import { fileURLToPath } from "node:url";
import { defineConfig } from "vite";

export default defineConfig({
  root: fileURLToPath(new URL("../../Sources/WingsDemo/Frontend", import.meta.url)),
  // Keep Vite's cache out of the frontend folder: SwiftPM copies that folder into the app.
  cacheDir: fileURLToPath(new URL("./node_modules/.vite", import.meta.url)),
  server: { port: 5173, strictPort: true, host: "localhost" },
  clearScreen: false,
});
