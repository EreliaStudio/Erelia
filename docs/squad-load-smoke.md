# Initial squad load smoke evidence (ERE-57)

Run the existing real dedicated server and independent Godot client prediction benchmark with squads enabled:

```bash
for players in 1 4 10; do
  python3 tests/run_performance.py /path/to/godot --players "$players" --seconds 10 --squads
done
```

Godot 4.5.1 stable (f62fdbde1); Linux shared runner, x86_64 AMD EPYC 9V74, nine visible logical CPUs; seed `performance-fixture`; flat clustered fixture, no injected delay or jitter, no active AI monsters, 10 seconds per roster, one sample each. Each real client predicts its controlled Hero, receives its three-slot roster, and must move and acknowledge within the existing prediction test. Server telemetry confirms 3/12/30 owned Heroes plus two demonstration fixtures. Archived output is in `squad-load-smoke-evidence.json` (includes per-window server counters and prediction results).

| Players | Heroes | Minimum measured Hz | Worst simulation p99 | Maximum active work | Active overruns | Peak server RSS |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 3 | 60.00 | 2.53 ms | 2.58 ms | 0 | 141.5 MiB |
| 4 | 12 | 59.88 | 3.58 ms | 24.52 ms | 1 | 141.6 MiB |
| 10 | 30 | 59.87 | 9.55 ms | 28.28 ms | 1 | 141.7 MiB |

All three harness runs returned success. The 10-player run had a 64.4 ms worst active tick gap and ~1.81 MB/s aggregate outgoing payload; it did not exercise graph pathfinding (no searches). The 4-player run built two navigation tiles, but no completed searches. A single 10-second flat scenario is **not** release qualification; percentiles and maxima are host-dependent, and per-window averages hide gaps. The two static fixtures are not active AI monsters. Post-load reports show no observers, loaded chunks, generation jobs or follower controllers; navigation cache may retain bounded data (two cached tiles in the 4-player run).

Remaining: matched unmodified v0.0.14 baseline, 120s x3 and 30-minute endurance, generated terrain, dispersed and clustered paths that actually exercise graph search, edits/stream churn, 0/12/30/60 active monsters, 0/50/100 ms RTT and jitter, portal/dungeon/targeted jump, real graphical captures and reference hardware. Existing `--generated`, `--dispersed`, `--prediction-rtt-ms`, `--jitter-ms`, `--lifecycle` and `--graphical` flags remain available, but are not claimed validated with squads yet.
