# Fractals

A [Wings](../../README.md) app written entirely in Swift. Explore the Mandelbrot set and its Julia sets: drag to move,
scroll to zoom. The menu "Computed by" switches between WebAssembly in the page and native code in the host. Both run
the same renderer, `FractalCore`.

```sh
../../Scripts/build-wasm-frontend.sh fractals     # the page; `wings build` or `wings dev` here do it too
swift run -c release Fractals
swift test                                        # the mathematics
WINGS_SELFTEST=1 swift run -c release Fractals    # page specs in the real web view
```

The page needs the toolchain described in [Frontends in Swift](../../Sources/Wings/Wings.docc/SwiftFrontends.md).

| Path | What |
|---|---|
| `Sources/FractalCore` | The renderer and the types both sides exchange; no dependencies |
| `Frontend` | The page with [ElementaryUI](https://github.com/elementary-swift/elementary-ui), compiled to WebAssembly |
| `Sources/Fractals` | The window and one binary command that renders natively |

## How fast is it?

960 × 606 pixels, Apple M4, release build, median of 5. Native times include the way to the host and back.

| Place | WebAssembly | Native, 1 core | Native, all cores |
|---|---|---|---|
| Mandelbrot set | 32 ms | 26 ms | 7 ms |
| Seahorse valley | 309 ms | 308 ms | 47 ms |
| Double spiral | 226 ms | 222 ms | 35 ms |
| Julia: dragon | 54 ms | 51 ms | 10 ms |
| Julia: rabbit | 89 ms | 84 ms | 14 ms |

For pure arithmetic, WebAssembly is about as fast as native code on one core. The host wins because it can use all of
them. WebAssembly shares the page's only thread, so `Painter` draws a rough picture first and pauses between bands of rows.

Measure it yourself: `WINGS_PAGE_TESTS=Tests/PageBenchmarks swift run -c release Fractals`
