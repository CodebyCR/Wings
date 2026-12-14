# Benchmarks

Tauri's benchmark scenarios (`bench/tests` in [tauri-apps/tauri](https://github.com/tauri-apps/tauri)) as Wings
apps, plus `bench_ipc`. Each app quits itself; `Scripts/run-benchmarks.sh` times start → exit with hyperfine
using Tauri's flags and writes `results/<date>.json`. Results and context: `docs/BENCHMARKS.md`.

The pages, the worker and the stylesheet of `bench_cpu_intensive`, and the page logic of the other scenarios,
are taken from Tauri (MIT or Apache-2.0, © The Tauri Programme within The Commons Conservancy). Changes:
`window.__TAURI__.core.invoke` → `window.wings.invoke`/`invokeBinary`, and inline scripts moved into files
because the Wings default CSP blocks inline scripts.
