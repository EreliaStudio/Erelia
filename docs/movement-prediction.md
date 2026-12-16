# Movement prediction and reconciliation

> The [multiplayer consolidation](multiplayer-consolidation.md) supersedes the
> one-view load harness and fixed-window input allowance described below.
> Historical evidence is retained.

The server continues to own all physical movement, collision, portal entry
and position persistence. The client does not send coordinates, velocities
or simulation time. It shares the existing capsule sweep implementation
with the server and predicts only against published, current collision chunks.

## Protocol and limits

- Each movement command contains a direction, jump intent, sequence number
  and server-issued movement epoch. Commands are accepted only in the current
  ready epoch; duplicate/older sequences are rejected. The existing
  authenticated 80-per-second input limit remains in force.
- The server executes at most one sequenced command per fixed 60 Hz tick.
  The server queue holds at most 16 commands; congestion drops the oldest
  unsimulated command. The highest retired sequence is acknowledged with
  position, vertical velocity, grounded state and readiness in snapshots
  (up to 30 Hz). No command causes extra simulation ticks.
- The client holds at most 32 unacknowledged commands. It reconciles from
  authoritative state and replays only the remaining commands at a fixed
  step. Grounded idle observers stop sending redundant commands after a single
  release input. If terrain is not known, it does not speculate across the missing
  collision region. Small presentation errors are smoothed only along a
  clear collision sweep. Epoch changes clear the entire prediction history.
- Remote snapshots carry the server simulation tick and player epoch.
  A bounded 16-sample buffer adapts to observed arrival jitter, interpolates
  monotonically, and freezes at the last known sample rather than
  extrapolating. Epoch changes snap to the authoritative destination.
- The legacy direction-only request remains supported before a client opts
  into sequencing, for existing headless fixtures; it cannot switch a
  sequenced observer back to legacy input.

## Reproduction

The deterministic prediction regression runs within the existing
`tests/performance_regression_test.gd` gate using real streamed collision.
The optional integration harness uses one production exploration view plus
additional authenticated headless peers, running through an ordered TCP
loopback proxy with seeded delay jitter. The test drives the normal view
input seam rather than injecting positions.

```sh
godot --headless --script tests/performance_regression_test.gd
python3 tests/run_performance.py godot --players 4 --seconds 6 --prediction-rtt-ms 50 --jitter-ms 5
for rtt in 20 50 100; do
  python3 tests/run_performance.py godot --players 10 --seconds 15 --generated --prediction-rtt-ms "$rtt" --jitter-ms 5
done
# Optional periodic ordered congestion burst:
python3 tests/run_performance.py godot --players 10 --seconds 15 --generated --prediction-rtt-ms 100 --jitter-ms 5 --congestion-ms 200
# On a graphical reference host (or Xvfb for graphical smoke testing):
python3 tests/run_performance.py godot --players 10 --seconds 15 --generated --prediction-rtt-ms 100 --jitter-ms 5 --graphical
```

Record actual application ping, first injected input to predicted motion and
first acknowledged input, largest correction, pending queue high-water mark,
remote presentation frame steps, settled divergence, and the server load
summary. The TCP proxy preserves ordering; it models bounded transport delay
and jitter, not packet loss or TCP congestion control. Graphical mode renders
one actual exploration view; it is not proof of graphical capacity for ten
separate clients. Input injection is not an OS input-to-photon benchmark.

## Validation status

ERE-31's final CI was successful; its earlier generated world p99 was
10.43 ms, and the controlled baseline, long endurance and reference GPU
measurements were not completed. ERE-32 adds tests and reproduction tooling;
record measured results separately. Do not infer measured latency performance
from configured delays or declare acceptance before the actual evidence.
