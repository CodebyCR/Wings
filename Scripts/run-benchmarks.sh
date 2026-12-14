#!/bin/sh
# Wings benchmarks after Tauri's (#25): helloworld, cpu_intensive, 3mb_transfer, timed from start to exit
# with hyperfine (same flags as Tauri: --warmup 3, --prepare "sleep 1"; hyperfine 2 also records the
# peak RSS of each run), plus binary size and IPC throughput. Optionally the same for Tauri's bench apps built locally.
#
#   Scripts/run-benchmarks.sh [--tauri <dir with bench_helloworld, bench_cpu_intensive, bench_files_transfer>] [--runs N]
#
# Writes Benchmarks/results/<date>.json and prints a summary. Not part of CI (macOS minutes).
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
TAURI=""
RUNS=10
while [ $# -gt 0 ]; do
  case "$1" in
    --tauri) TAURI=$(cd "$2" && pwd); shift 2 ;;
    --runs) RUNS=$2; shift 2 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
command -v hyperfine >/dev/null || { echo "hyperfine is missing: brew install hyperfine" >&2; exit 1; }

# Fixture for the transfer scenario. Both apps read ~/.tauri_3mb.json; HOME points here so the real
# home folder stays untouched.
DATA="$ROOT/Benchmarks/.data"
mkdir -p "$DATA"
[ -f "$DATA/.tauri_3mb.json" ] || curl -sSL -o "$DATA/.tauri_3mb.json" \
  https://github.com/lemarier/tauri-test/releases/download/v2.0.0/json_3mb.json

(cd Benchmarks && swift build -c release -q)
BIN=$(cd Benchmarks && swift build -c release --show-bin-path)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# name|command pairs, Wings first, then Tauri.
set -- \
  "wings_hello_world|$BIN/bench_helloworld" \
  "wings_cpu_intensive|$BIN/bench_cpu_intensive" \
  "wings_3mb_transfer|$BIN/bench_3mb_transfer"
if [ -n "$TAURI" ]; then
  set -- "$@" \
    "tauri_hello_world|$TAURI/bench_helloworld" \
    "tauri_cpu_intensive|$TAURI/bench_cpu_intensive" \
    "tauri_3mb_transfer|$TAURI/bench_files_transfer"
fi

ARGS=""
for pair in "$@"; do
  name=${pair%%|*}; exe=${pair#*|}
  ARGS="$ARGS -n $name '$exe'"
done
# hyperfine 2 runs commands without a shell, so HOME is set for hyperfine and inherited by every app.
eval HOME="'$DATA'" hyperfine --warmup 3 --prepare "'sleep 1'" --runs "$RUNS" --export-json "$TMP/hyperfine.json" --style basic $ARGS >&2

# Binary sizes: the executable, and for Wings the resource bundle next to it (Tauri embeds its assets).
: > "$TMP/size.txt"
for pair in "$@"; do
  name=${pair%%|*}; exe=${pair#*|}
  bundle=0
  case "$name" in wings_*)
    b=$(ls -d "$BIN"/WingsBenchmarks_$(basename "$exe").bundle 2>/dev/null || true)
    [ -n "$b" ] && bundle=$(find "$b" -type f -exec stat -f%z {} + | awk '{s+=$1} END {print s+0}')
  esac
  echo "$name $(stat -f%z "$exe") $bundle" >> "$TMP/size.txt"
done

# IPC throughput (Wings only), median of 5 runs.
: > "$TMP/ipc.txt"
for i in 1 2 3 4 5; do
  HOME="$DATA" "$BIN/bench_ipc" | sed -n 's/^BENCH_IPC //p' >> "$TMP/ipc.txt"
  sleep 1
done

mkdir -p Benchmarks/results
RESULT="Benchmarks/results/$(date +%Y-%m-%d).json"
python3 - "$TMP" "$RESULT" "$TAURI" <<'PY'
import json, os, platform, statistics, subprocess, sys
tmp, result_path, tauri = sys.argv[1:4]
def sh(*cmd, cwd=None):
    try: return subprocess.run(cmd, capture_output=True, text=True, cwd=cwd).stdout.strip()
    except Exception: return ""
hf = json.load(open(os.path.join(tmp, "hyperfine.json")))["results"]  # hyperfine 2.x schema
def metric(r, key):
    return [m[key]["value"] for m in r["measurements"] if key in m]
exec_time, rss = {}, {}
for r in hf:
    wall = metric(r, "time_wall_clock")
    exec_time[r["name"]] = {
        "mean": round(statistics.mean(wall), 4), "stddev": round(statistics.stdev(wall), 4) if len(wall) > 1 else 0,
        "median": round(statistics.median(wall), 4), "min": round(min(wall), 4), "max": round(max(wall), 4),
        "user": round(statistics.mean(metric(r, "time_user")), 4), "system": round(statistics.mean(metric(r, "time_system")), 4),
        "runs": len(wall),
    }
    # Peak RSS of the app process only (WebKit's WebContent/Networking/GPU processes are separate).
    rss[r["name"]] = int(statistics.median(metric(r, "memory_peak_resident")))
size = {l.split()[0]: {"executable": int(l.split()[1]), "resources": int(l.split()[2])} for l in open(os.path.join(tmp, "size.txt"))}
ipc_runs = [json.loads(l) for l in open(os.path.join(tmp, "ipc.txt")) if l.strip()]
ipc = {k: round(statistics.median(r[k] for r in ipc_runs), 1) for k in ipc_runs[0]} if ipc_runs else {}
data = {
    "created_at": sh("date", "-u", "+%Y-%m-%dT%H:%M:%SZ"),
    "machine": {"cpu": sh("sysctl", "-n", "machdep.cpu.brand_string"), "macos": platform.mac_ver()[0], "swift": sh("swift", "--version").splitlines()[0] if sh("swift", "--version") else ""},
    "wings_commit": sh("git", "rev-parse", "--short", "HEAD"),
    "tauri": {"build": "local cargo build --release" if tauri else None, "commit": sh("git", "rev-parse", "--short", "HEAD", cwd=tauri) if tauri else None, "rustc": sh("rustc", "--version") if tauri else None},
    "method": "hyperfine 2 --warmup 3 --prepare 'sleep 1' (flags as tauri-apps/tauri bench); peak RSS = median of runs, app process only",
    "exec_time": exec_time, "binary_size": size, "max_rss_app_process": rss, "wings_ipc": ipc,
}
json.dump(data, open(result_path, "w"), indent=1, sort_keys=True)
# Raw hyperfine data too, with commands reduced to file names (no local paths in the repo).
raw = json.load(open(os.path.join(tmp, "hyperfine.json")))
for r in raw["results"]:
    r["command"] = os.path.basename(r["command"])
json.dump(raw, open(result_path.replace(".json", ".hyperfine.json"), "w"), indent=1)
print(f"\nwritten {result_path}\n")
print(f"{'scenario':24} {'mean s':>8} {'± s':>7} {'exe KB':>8} {'res KB':>7} {'RSS MB':>7}")
for name, t in exec_time.items():
    s = size.get(name, {}); r = rss.get(name, 0)
    print(f"{name:24} {t['mean']:8.3f} {t['stddev']:7.3f} {s.get('executable',0)//1024:8} {s.get('resources',0)//1024:7} {r/1048576:7.1f}")
if ipc: print("\nWings IPC (median of 5):", json.dumps(ipc))
PY
