# Runtime performance

> See [chunk preparation, rendering and streaming](chunk-performance.md) for
> current meshing, generation, world retirement and profiling details.
> The [multiplayer consolidation](multiplayer-consolidation.md) supersedes the
> scheduling and load-harness details below. Earlier measurements are retained
> as historical evidence.

## Design

The dedicated server runs authoritative movement on the fixed 60 Hz physics
callback. Chunk scheduling remains at 20 Hz and player snapshots at up to
30 Hz; unchanged snapshots use a 250 ms heartbeat. Ordinary RPCs retain their
20 requests/second rate limit, while authenticated movement requests have a
separate bounded allowance of 80 per second. The client sends movement changes
at up to 60 Hz, with a 100 ms heartbeat for held inputs.

Chunk generation and collision polygon preparation run in bounded worker
batches; immutable voxel snapshots and revision checks prevent obsolete
results from entering the physics space. Physics resources are published on the
owning thread. Empty chunks require no collision job, and unchanged empty
neighbors do not invalidate seams. The client similarly prepares visual and
collision arrays off-thread and uploads them within a soft frame budget.
Collider debug meshes are allocated only in F7 mode and released afterward.
The server retains prepared World metadata while unloading all unused chunks.

## Reproduction

Use Godot 4.5.1 and the normal SQLite extension setup. Run from the repository:

```sh
godot --headless --script tests/performance_regression_test.gd
python3 tests/run_performance.py godot --players 1 --seconds 10
python3 tests/run_performance.py godot --players 4 --seconds 10
python3 tests/run_performance.py godot --players 10 --seconds 12
python3 tests/run_performance.py godot --players 10 --seconds 12 --dispersed
python3 tests/run_performance.py godot --players 20 --seconds 12
python3 tests/run_performance.py godot --players 10 --seconds 12 --generated
```

The test uses authenticated production clients over loopback with bounded
state retention and active movement. The server emits opt-in three-second
`PERF_METRICS` windows (`ERELIA_PERF_METRICS=1`): actual physics callback rate,
work percentiles, overruns, live observers, resident/dirty chunks, pending
generation/layout, Godot static memory and application payload bytes (not
TCP/TLS overhead). The runner samples Linux server RSS and process CPU usage (100% equals one
logical core), and aggregate headless load-client RSS; these are not GPU
measurements. It also reports the longest observed gap between physics
callback starts and samples application-level /ping RTT once per client per
second; RTT is not input-to-motion latency.
The target applies to windows with all requested players ready throughout.
Timing thresholds are reported rather than pretending shared CI runners are
reference hardware.

For longer experiments, use the manually dispatched **Runtime performance
profiling** workflow (60 or 1800 seconds, selectable roster and terrain). It
is not triggered by routine PRs; its sole artifact is the numeric log.

## Preliminary measurements

Development tests using Godot 4.5.1 headless, Linux x86-64, nine logical CPUs,
loopback; performed before the final empty-chunk fast path. These are not a
controlled baseline-versus-final comparison.

| Scenario | Minimum measured Hz | Worst p99 callback work | Active peak RSS |
|---|---:|---:|---:|
| 10 clustered, flat, 10 s | 59.99 | 8.00 ms | 144 MiB |
| 10 dispersed, flat, 12 s | 59.98 | 6.96 ms | 158 MiB |
| 20 clustered, flat, 12 s | 59.98 | 10.20 ms | 152 MiB |
| 10 clustered, generated, 12 s | 59.89 | 10.43 ms | 633 MiB |

All observed chunks were released after disconnect. Generated-world metadata
and allocator retention did not disappear with the chunks; a long endurance
test is needed to distinguish legitimate retention from leaks. Generated
world preparation also showed a one-off 353 ms callback spike; the 10 ms p99
target was not met in every scenario. Client FPS/GPU, Internet latency and
long-duration stability are not established by these headless measurements.
Full local prediction/reconciliation belongs to ERE-32.

## Supplemental tooling check

A separate local Godot 4.8 headless run (not the pinned release) passed the
regression script and four-client flat smoke test: 60.13 Hz, 5.61 ms p99
callback work, 22.81 ms maximum callback gap, 8.86 ms application ping RTT
p95 (24 samples, no probe timeouts), 22.5% of one logical CPU during the
active phase, and 125.5 MiB peak server RSS. All four players moved and
all observed chunks were released. Treat this as a diagnostics smoke test,
not a comparable Godot 4.5.1 benchmark.
