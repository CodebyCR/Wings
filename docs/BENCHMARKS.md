# Messungen

## IPC: binär (`wings://ipc`) gegen JSON + Base64 (#4)

Rundreise von N Bytes Seite → Swift → Seite, inklusive Kodieren/Dekodieren in JS. Binär:
`wings.invokeBinary("echoBytes", bytes)` → `Blob` → `arrayBuffer()`. JSON: Base64 in JS,
`wings.invoke("echoBase64", { data })`, Base64 zurück. Median aus 3 Serien, je Serie
`min(200, max(3, 16 MB / N))` Aufrufe (WebKit rundet `performance.now()` auf 1 ms).

```sh
WINGS_PAGE_TESTS=Tests/PageBenchmarks swift run -c release WingsDemo
```

Stand 2026-12-14 – Apple M4, macOS 27.2, Swift 6.4.2, Release-Build:

| Größe | binär | JSON + Base64 | Faktor | binär (Rundreise) |
|---|---|---|---|---|
| 16 KB | 0,25 ms | 0,27 ms | 1,1× | 63 MB/s |
| 256 KB | 0,38 ms | 2,78 ms | 7,4× | 667 MB/s |
| 1 MB | 0,88 ms | 11,3 ms | 12,9× | 1,1 GB/s |
| 8 MB | 5,7 ms | 91,7 ms | 16,2× | 1,4 GB/s |
| 32 MB | 22,3 ms | 391 ms | 17,5× | 1,4 GB/s |

Kleine Aufrufe: `invoke` 0,064 ms, `invokeBinary` 0,12 ms (fetch + CORS kosten etwas mehr).

**Folgerung:** Unter ~16 KB ist es egal; ab einigen hundert KB `invokeBinary` verwenden, für
gewöhnliche Commands mit kleinen Daten bleibt `invoke` schneller. 64 MB in einem Aufruf getestet.
