# ERE-50 — Native navigation / collision surface probe

Status: initial experiment, not an integrated navigation service.

## Reproduction

Run `godot --headless --script tests/navigation_surface_probe_test.gd` with
Godot 4.5.1. The fixture assembles the actual catalog's grass cubes, wood
deck, low roof, oriented ramp, stair, slab and stone wall into a 16³ voxel
chunk. All three comparisons use its existing collision triangle collector;
no decorative render mesh or height-map substitute is used.

The worker-safe candidate extractor accepts upward collision triangles and
samples discrete XZ centers without discarding the vertical coordinate. It
preserves distinct floors, slope height, and chunk offsets. Candidate
identity is quantized to 1 mm only to deduplicate shared triangle boundaries.
This is a coarse sampling experiment, not an exhaustive coverage guarantee
for arbitrarily shaped authored geometry. The sample step must divide the
chunk side.

The fixture's reference AStar3D graph validates each candidate with the actual
Hero controller and replays no-jump transitions in four cardinal directions.
Its directional edge checks and bounded reachability oracle are test-only,
synchronous baselines. This reference cannot be built each server tick.
It does not yet support other profiles, off-mesh actions or chunk seams.

The native NavigationMesh is baked from the same collision triangles. The
test waits for asynchronous map publication, requires a valid path endpoint
(rather than a possibly partial path), and checks both connected floors and
unreachable cross-floor queries. Its geometry is not proof of an executable
capsule route.

## Initial sample (local Godot 4.5.1, headless)

One test run, 100 alternating reachable and unreachable queries:

| Metric | Observed |
| --- | ---: |
| Collision triangles | 140 |
| Geometric candidates | 315 |
| Physics-validated graph nodes | 292 |
| Candidate extraction | 755 µs |
| Reference graph build | 1,567,887 µs |
| Native polygons | 44 |
| Native bake | 4,136 µs |
| Native path query p95 | 18 µs |
| AStar3D path query p95 | 30 µs |
| Bounded graph reachability p95 | 219 µs |

The bounded oracle reports reachability only, not a weighted path. These
are single-run measurements, not acceptance thresholds or a ten-player
benchmark. Godot rounded the requested 0.26 m agent radius upward at 0.25 m
cell resolution and rounded 1.8 m height upward at 0.125 m cell height.
Consequently the native bake is conservative relative to the physics profile;
narrow passage equivalence has not been demonstrated.

## Next experiments / limitations

- Measure multiple resolutions, two profiles, all voxel orientations and
  alias variants, physical slope/stair links, diagonals, chunk seams,
  streamed invalidation, update latency, and retained memory.
- Use native route finding where verified, with authoritative terrain and
  controller checks on selected transitions. Do not select a whole-world
  navmesh or full synchronous physical graph build from these measurements.
- Preserve explicit action links for authorized jumps and one-way drops;
  no jump or shaft transitions are included in this experiment.
- Add bounded, asynchronous per-chunk data generation, revisioned
  publication, hierarchical connectivity and path budgets in ERE-51 after
  the remaining ERE-50 correctness and comparison criteria pass.

## Physical validation increment

The shared `surface_probe.gd` now certifies standing and directed walking
using the existing CharacterMotion controller with identical capsule defaults.
It refuses unknown space and checks support along bounded no-jump transitions.
A separate downward shaft query checks a supported landing and a continuous
loaded vertical sweep; it cannot produce an upward or walking connection.
A configurable capsule demonstrates a short creature under a roof that blocks
the Hero. All eight transforms of slope and stair receive physical standing
checks. A mixed grass/road X seam is traversed in both directions. Wall, void,
low roof and reversed shaft are rejected. The default motion controller's
constants remain unchanged; profiles change only explicitly configured probes.

Run `godot --headless --script tests/navigation_clearance_test.gd`.
The native benchmark was repeated on Godot 4.5.1 after switching the reference
graph to the shared probe: 315 candidates, 292 nodes, 671 µs extraction,
1,165,223 µs exhaustive graph build, 1,648 µs native bake, 10 µs native query
p95, 23 µs AStar3D p95, 166 µs bounded reachability p95. These are measurements
of one small fixture, not release thresholds. Native navmesh remains useful
as a benchmark; the physically certified directed graph is the authoritative
walking topology because native voxelization rounds the capsule and cannot
represent the exact controller's directed transitions. ERE-51 schedules the
expensive physics checks incrementally and reuses the result.
