# Chunk preparation, rendering and streaming

This extends [multiplayer consolidation](multiplayer-consolidation.md). The
simulation still runs at 60 Hz. The default interest volume, source assets,
world seed, visibility distances and network format are unchanged.

## Measurements

The table compares main at `3d133aa3dd9460eb7728e8a33431087c3f9f42db`
with this change on Linux x86-64, Godot 4.5.1, AMD EPYC 9V45, nine logical
CPUs visible to Godot. Each pair is baseline → optimized. Times are medians
of 25 warm calls per fixture, in milliseconds. Terrain generation, mesh
upload, physics body publication, transfer and frame rendering are excluded.

| Fixture | Client visual + collision | Server collision | Visible triangles | Mesh vertices |
| --- | ---: | ---: | ---: | ---: |
| Empty | 0.006 → 0.004 | 0.003 → 0.004 | 0 → 0 | 0 → 0 |
| Solid | 45.429 → 1.090 | 21.524 → 1.045 | 3,072 → 12 | 9,216 → 24 |
| Enclosed solid | 42.119 → 0.907 | 20.936 → 0.902 | 0 → 0 | 0 → 0 |
| Flat with grass | 24.403 → 0.709 | 11.279 → 0.676 | 2,048 → 20 | 6,144 → 40 |
| Terraces and slopes | 20.046 → 2.150 | 9.284 → 1.188 | 1,728 → 394 | 5,184 → 916 |
| Sparse stairs | 2.274 → 0.728 | 1.011 → 0.286 | 320 → 320 | 960 → 640 |

A graphical Wild Coast run at spawn with the level-two city, 75 resident
chunks and a 960 × 532 exploration viewport reduced terrain triangles from
47,388 to 6,162, vertices from 142,164 to 12,438 and terrain surfaces from
114 to 39. The whole viewport reported 69 → 25 draw calls. This measurement
used Mesa llvmpipe. Hardware GPU performance and endurance need separate
runs. Use the same camera and a settled scene when comparing counts.

## Correctness boundaries

- Merge only complete opaque unit faces with matching voxel code and
  orientation, repeating UVs and identical collision geometry. Preserve the
  authored clipper for details and partial neighbors. The client shares one
  scan across visual and collision geometry. Each worker owns its clip cache.
- Batch compatible opaque tiles in a texture array. Use independent materials
  for translucent, incompatible or unsupported tiles. Empty payloads count
  towards readiness without adding a scene node. Debug meshes are lazy.
- Invalidate geometry by revision at touching seams. A prediction can reuse
  pending commands only when the authoritative starting state and collision
  revision still match exactly. World resets discard prediction history.
- Write strata and prefab overrides directly to packed chunk buffers.
  Authoring tools still receive editable cell dictionaries. Check fixed
  reservations out to the three-radius candidate halo plus one prefab radius.
  Each terrain caches at most 512 completed passage plans.
- Share recursively read-only city data. Construction edits copy buildings
  and replace road history. Serialization runs on the database worker. Only
  successful writes replace published state. Layout workers receive separate
  copies of mutable progress flags.
- Keep layout planning on background workers. Player state, position saves,
  terrain requests and collision batches use the high priority queue. This
  allows joins and live streaming to progress on machines where a single
  background worker is occupied by a layout.
- Retain active worlds and reciprocal portal destinations. Fully drained,
  unprotected terrain becomes eligible for release after 60 seconds. World
  membership, progression, portal links and persisted data stay in the registry.
  A terrain can be rebuilt from that state. Heap RSS may remain high after
  release because the allocator can keep its pages.

## Reproduction

Use the project's normal editor import and SQLite setup. Copy the benchmark
script unchanged into the baseline checkout for the first command. For the
graphical comparison, copy `tests/prediction_network_test.gd` into that
checkout as well. The older controller reports null for unavailable counters.

```sh
godot --headless --script tests/chunk_benchmark.gd
godot --headless --script tests/performance_regression_test.gd
godot --headless --script tests/floating_world_test.gd
python3 tests/run_biomes.py godot
python3 tests/run_network.py godot
python3 tests/run_performance.py godot --players 10 --seconds 15 --strict
python3 tests/run_performance.py godot --players 10 --seconds 15 --strict --generated --built-city --prediction-rtt-ms 50 --jitter-ms 5
python3 tests/run_performance.py godot --players 10 --seconds 15 --strict --generated --built-city --dispersed --prediction-rtt-ms 50 --jitter-ms 5
python3 tests/run_performance.py godot --players 1 --seconds 12 --generated --built-city --graphical --prediction-rtt-ms 50 --jitter-ms 5
```

Run network scenarios sequentially. `LOAD_READY_MS` includes the full initial
interest and local collision readiness across the roster. `LOAD_SCENE` reports
resident geometry for the first view. Viewport draw calls and primitives are
frame counters and include non-terrain objects. `LOAD_SUMMARY` separates
active simulation work from wall-clock tick gaps during all phases. Clients
share one process. Its peak RSS is aggregate memory for all views.
