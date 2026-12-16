# Multiplayer performance consolidation (ERE-31 / ERE-32)

Baseline: `main` at `5d1da9b1372b4b6f6e74c52cd8c8b491770720b0` (both PRs merged). This is an incremental consolidation, not a capacity certification. The acceptance criteria remain open until all required validation has passed.

## Implementation

- Fixed 60 Hz simulation is driven only by the physics callback. Main-thread socket polling, snapshot production, chunk collection/publication and position checkpoint scheduling run from the process callback. Service deadlines use monotonic wall time and skip missed slots rather than catch up. Collision RIDs and scene/physics interactions still belong to the owning thread; this intentionally does **not** move Godot physics to an arbitrary worker. Wall-clock gaps are measured separately from physics callback work, so moving work out of the callback cannot hide stalls.
- World layout requests coalesce per world; at most two layouts are prepared concurrently. Generation uses four shared in-flight jobs, round-robin per observer, and rotates world publication. Chunk publication has a 64-chunk unload batch, a global 12-chunk outbound limit per streaming pass, a per-peer limit of three and soft service deadlines. A single Godot engine publication may exceed a soft deadline. Transient snapshots are scheduled before bulk data and chunk enqueues include the payload size in a 24,000-byte bulk high-water threshold; reliable WebSocket ordering still imposes unavoidable head-of-line blocking.
- Natural passage planning and surface sampling are expensive for generated worlds. Prepare a bounded 25 × 25 spawn-height snapshot with the layout worker, including the current city overlay. Rebuild it on committed overlay refresh. Stagger initial observer publication, and rotate unready spawn attempts independently from ready-player simulation. The same deterministic spawn candidates, collision sweeps and world reservations are preserved.
- Administrative city placement uses private immutable planning inputs on at most two workers, rejects stale results when city/event state changes before publication, and retains existing authorization and storage checks. Position writes are still coalesced per account; max four checkpoint tasks are in flight. All acknowledged persistence and collision checks remain authoritative.
- Keep ordinary RPC rate at 20/s. Structurally valid authenticated movement uses a 32-command token bucket refilled at 80/s instead of an abrupt fixed one-second boundary. This accommodates a bounded backlog without granting unbounded bursts; malformed and unauthenticated messages still use the ordinary budget. Socket polling rotates with a soft global deadline, and valid movement and ping need not wait behind disk-bound RPCs. Session and deferred-request limits remain in place.
- Share the controller as before; reuse internal physics test result objects with distinct storage for horizontal hits and nested step probes. Public `cast()` keeps its independent result ownership. Camera endpoints are verified in the physics callback and interpolated in the render callback, snapping on epoch changes, large corrections or obstructed camera paths. Correction counts distinguish actual errors above 0.001 voxel from reconciliation calls.

## Load and acceptance protocol

`tests/run_performance.py` now uses **one real exploration view, collision
space, prediction/reconciliation controller and authenticated WebSocket per
player**, including minimal-latency runs. Only the primary view renders in
optional graphical mode; every view runs its actual movement and chunk
publication code. They share one client process on the measurement host, so
aggregate client RSS/frame time is not a single-client GPU benchmark.

All peers must achieve at least 1 voxel cumulative authoritative travel,
0.35 voxel maximum displacement, three snapshots, prediction before its
first acknowledgement, empty pending input at settlement, and at most 0.25
voxel settled divergence. Motion across epoch changes is excluded from
travel. A clustered multi-player run must observe moving remote avatars,
with max rendered frame step <= 0.55 voxel and p95 absolute change between
successive frame steps <= 0.15 voxel. These are explicit initial functional
regression thresholds, **not** universal perceptual quality guarantees; step
metrics also depend on frame cadence. The test samples rolling bounded
windows for percentiles and records max remote step across the full run.
A dispersed fixture additionally verifies actual initial separation. No
player may merely authenticate and remain idle. RTT probes go to every peer.

Initial input response is measured after current collision and interest are
fully published on each peer. Preparation/streaming windows and worst tick
gaps remain in the report. The lifecycle option adds longer path segments,
jump requests through the real input seam, an activity check every 30 s,
and rotating authentication/disconnect/reconnect while the other peers
continue to move. It records chunk crossings, upward samples, reconnects,
and requires fresh movement after a reconnect. It does not by itself prove
dungeon traversal, portal transitions, city construction under concurrent
load, or server restart; existing feature integrations remain mandatory.

The `--generated` deterministic seed selects Wild Coast (world-4 template)
as the first city floor: size 4800 × 256 × 4800 voxels, or 300 × 300 chunks,
12 camps, four minor and one major dungeon, terrain relief, vegetation and
progression portal. `--built-city` uses the real administrative construction
command in a temporary setup database to construct the hall, forge, workshop
and mage tower at level 2 before the benchmark server starts. No production
world is modified. `--generated --dispersed` selects separated existing road
columns via the normal terrain builder and saves initial positions to this
fixture only; players must restore at separated positions and then travel
using the real protocol. Do not equate fixture setup with in-game completion.

Run sequentially on an otherwise idle reference host with Godot 4.5.1 and
pinned SQLite (`python3 tools/install_sqlite.py`, then editor import):

```sh
godot --headless --script tests/performance_regression_test.gd
python3 tests/run_performance.py godot --players 1 --seconds 10
python3 tests/run_performance.py godot --players 4 --seconds 10 --prediction-rtt-ms 20
python3 tests/run_performance.py godot --players 10 --seconds 30 --strict
python3 tests/run_performance.py godot --players 10 --seconds 30 --dispersed --prediction-rtt-ms 50 --jitter-ms 5 --strict
python3 tests/run_performance.py godot --players 20 --seconds 30
for rtt in 20 50 100 200; do
  python3 tests/run_performance.py godot --players 10 --seconds 60 --generated --built-city --prediction-rtt-ms "$rtt" --jitter-ms 5
 done
python3 tests/run_performance.py godot --players 10 --seconds 60 --generated --built-city --dispersed --prediction-rtt-ms 50 --jitter-ms 5
python3 tests/run_performance.py godot --players 10 --seconds 60 --prediction-rtt-ms 200 --jitter-ms 20 --congestion-ms 200
python3 tests/run_performance.py godot --players 10 --seconds 1800 --generated --built-city --prediction-rtt-ms 50 --jitter-ms 5 --lifecycle --strict
```

Use `--graphical` on a desktop host with a real display and record the actual
GPU, driver, rendering settings and separately measured single-client FPS.
The script's combined process-frame times and headless tests do not establish
GPU frame rates. `--strict` enforces >= 59 Hz, p99 work < 10 ms and no more than
one overrun per eligible three-second window at 10 players. Examine all
phase gap/overrun metrics too; the 59 Hz tolerance accounts for sampling
window edges, not permission for persistent tick loss. Stress at 20 is a
characterization, not a required capacity. The seeded TCP proxy preserves
ordering and adds delay/jitter/periodic queueing; it cannot represent packet
loss or real TCP congestion control. The deterministic predictor check
also exercises lost sequenced commands and retirement by a later ack.

For a controlled historical comparison, the manual profiling workflow can
run the 60-second scenario sequentially on the **same runner** with unchanged
`main` code from the baseline commit and the same strengthened test scripts.
The historical direction-only harness remains available via
`--legacy-comparison`; it does not count as prediction acceptance. Standard
CI uses brief four-player real prediction smoke tests and pre-existing suites.
Long and reference-city runs are manually dispatched, retain compact numeric
reports, and produce no automatic image/video artifacts.

## Development evidence (not final-head certification)

Machine: Linux 6.18.64 x86_64, AMD EPYC 9V45 96-Core Processor (9 available
logical CPUs), about 9.7 GiB RAM. Engine Godot `4.5.1.stable.official.f62fdbde1`,
SQLite v4.6 verified against the pinned SHA256. Source headless executions,
sequential loopback/TCP proxy, no dedicated reference GPU.

A paired, historical-protocol (legacy) generated-world test on the baseline
and an early consolidation checkpoint used the same `performance-fixture`
seed, ten authenticated active clients and 12 seconds of movement. Both
reported all ten moving. The baseline p99 missed the target. The early
checkpoint reduced physics work but still had preparation spikes.

| Metric | Baseline main | Early consolidation |
| --- | ---: | ---: |
| Minimum active Hz | 59.931 | 59.970 |
| Worst active-window p99 work (ms) | 12.070 | 4.599 |
| Worst active callback (ms) | 17.775 | 5.471 |
| Ready roster time (ms) | 26,360 | 24,232 |
| Application ping p95 (ms) | 17.167 | 8.501 |
| Active server peak RSS (KiB) | 654,336 | 653,108 |
| After-disconnect RSS (KiB) | 646,048 | 646,028 |

Subsequent development runs used the strengthened all-client prediction
harness. They were collected across incremental checkpoints; do not treat
this as a single frozen-head run. The same-world 100 ms run after moving
spawn data to the worker had a 51.452 ms worst all-phase tick gap (versus
hundreds of milliseconds before the change), 0.194 ms maximum spawn step,
and 0.615 ms maximum reset. Further investigation and reference-machine
replication are still required.

| Scenario | Active / requested | Min Hz | Worst p99 (ms) | Measured ping p95 (ms) | Max settled divergence (voxels) | Timing target |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| Flat 1, minimal RTT, 6 s | 1/1 | 60.005 | 0.598 | 8.723 | 0 | Met |
| Flat 4, RTT 20 ms, 6 s | 4/4 | 60.003 | 1.769 | 27.692 | 0 | Met |
| Flat 10, minimal RTT, 9 s | 10/10 | 59.969 | 13.208 | 15.261 | 0 | **Missed** |
| Flat 10 dispersed, RTT 50 ms ±5 ms, 9 s | 10/10 | 59.991 | 4.721 | 72.021 | 0 | Met |
| Flat 20 stress, minimal RTT, 9 s | 20/20 | 59.707 | 12.164 | 24.717 | 0 | **Missed (stress)** |
| Generated 10, RTT 100 ms ±5 ms, 12 s | 10/10 | 59.999 | 3.752 | 125.772 | 0 | Met |
| Flat 10, RTT 200 ms ±20 ms + 200 ms queueing, 12 s | 10/10 | 59.964 | 3.759 | 401.411 | 0 | Met |
| Reference city level 2, 10, RTT 50 ms ±5 ms, 12 s | 10/10 | 59.976 | 2.841 | 71.195 | 0 | Met |
| Flat 10 lifecycle, RTT 50 ms ±5 ms, 45 s | 10/10 | 59.654 | 5.395 | 70.580 | 0 | Met |

The last scenario reached the 32-command client bound without disconnecting;
all ten converged. The nominal generated scenario had 12 peak pending inputs,
0.000252 voxel largest correction, and 0.038325 voxel p95 remote frame step
change. The flat ten-player local timing miss is retained, not averaged away.
See `performance-consolidation-evidence.json` for the recorded summaries and
per-player diagnostics. The earlier reference-city fixture aborted due to
an integer/float array comparison in its setup assertion; after correcting
it, the reference-city run passed with all four buildings at level 2. It
recorded a 102.218 ms all-phase wall tick gap despite a 5.698 ms maximum
physics callback, so preparation is not certified. The 45-second flat
lifecycle smoke passed with two reconnects, verified chunk crossings for
all ten peers, zero ping timeouts and zero settled divergence. Its worst
active tick gap was 90.427 ms. Neither run constitutes 30-minute endurance.

## Remaining acceptance gaps

- Repeat the frozen-head baseline/final comparison with the same strengthened
  harness, including a populated city and generated dispersed roster.
- Measure sustained timing, input starvation, network pressure and memory
  stabilization over 30 minutes. World layout metadata remains resident for
  prepared worlds, and after-disconnect RSS is deliberately not called a leak
  or leak-free without repeated cycles. Per-account persistence queue entries
  are coalesced but distinct-account churn still needs a measured bound.
- Exercise the complete under-load lifecycle matrix, including progression
  world changes, dungeon entry/exit, teleportation, simultaneous world
  preparation, city edits and save/restart, not merely separate feature
  tests. Real packet loss and actual graphical FPS on a reference GPU remain
  unverified. Keep both Linear tickets open until their criteria are met.
