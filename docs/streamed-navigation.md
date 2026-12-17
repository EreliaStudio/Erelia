# ERE-51 — Streamed walking navigation

## Current implementation

The server owns a single low-priority worker lane across regions. A request
is identified by entity, generation, physical profile, region lifetime and
a bounded local chunk scope. A superseding request cancels the previous one.
An independent retained origin and request halo contribute server-only
streaming interests; existing client chunk delivery remains observer-scoped.
Only published collision geometry is accepted. Each chunk publication gets a
monotonic stamp, including an empty chunk; dirty or unloaded chunks have no
valid stamp. The 3D halo covers profile clearance and seam transitions.
Workers receive immutable packed triangle snapshots and return geometric
candidates, never physics RIDs. Main-thread validation is incremental and
uses the shared capsule controller. Cached tile edges are directed, cardinal,
and exclude jumps and shaft actions.

Native AStar3D was measured in ERE-50; the production bounded search uses a
worker-private deterministic A* heap over the certified graph. The coarse
graph unions weak components per tile and follows directed seam connections
backward from the target. Coarse connectivity is only a conservative filter,
not proof of a directed path. Fine search checks physical edges. Partial
paths are explicit when the bounded scope/frontier or expansion budget is
reached; complete-scope disconnected queries return unreachable.
Route results carry the tokens for all used tile halos. A consumer must
validate the result/segment immediately before committing motion; no
teleportation or per-tick replacement of paths. Current AI consumers are
planned in ERE-52 and ERE-55.

Current fixed caps: 64 outstanding request/results, 24 tiles per request,
48 cache tiles, 32 MiB conservative accounted cache, 8 MiB triangle snapshot,
4096 candidates per tile, 8192 search nodes/expansions, 512 returned points,
512 retained interest coordinates across regions, one worker or tile builder.
The cache accounting is a conservative container estimate, not RSS. Build
and search results are rejected on cancellation, region retirement, or halo
stamp mismatch (including identical-byte reload). Cache LRU does not force
global rebuild. One physics probe is an indivisible unit; the main-thread
deadline is soft and metrics report the longest unit/service call.

## Reproduction and initial evidence

Godot 4.5.1: `godot --headless --script tests/navigation_stream_test.gd`.
The actual ChunkStore generates and publishes two 16³ flat chunks, finds a
cross-seam route, validates a segment, invalidates on unload, regenerates and
checks the new stamp/route, verifies warm-cache reuse and deterministic points,
cancels work on region retirement, and tests request admission at the cap.
Local sample after flat sweep optimization: 3,374,575 µs first route,
257,280 bytes peak accounted cache, 4 builds, 4 searches, 64-request peak,
6,508 µs maximum service call, 4,556 µs maximum probe, 64 µs max snapshot.
This is not a 60 Hz production qualification; the probe exceeds the 1 ms
service target on this machine. Additional multilevel, moving actor,
overlay-race and load fixtures are required before closing the story.


## Expanded validation

`tests/navigation_stream_test.gd` now drives the actual controller along
the certified seam path and edits a city overlay while a cached path search
is in flight. The dirty/unloaded halo invalidates the old route immediately;
the stale worker result is rejected and the wall makes the target unreachable.
Observed stale result count: 1, total builds 6; initial route 3,478,126 µs.

`tests/navigation_multilevel_test.gd` builds eight collision chunks containing
two stacked floors, a ramp crossing X/Y seams, Z seams and a disconnected
balcony. All five queries pass: ground, upper, upper reverse, inaccessible
upper from ground, and inaccessible balcony across a gap. The fixture
exposed a real slope-controller deceleration: fixed flat travel time was
insufficient. Directed validation now adapts to actual horizontal progress
with a bounded step count. A plain full-block ledge is not assumed walkable
just because its height equals nominal STEP_HEIGHT. Local sample: eight
tiles, 93,696 accounted bytes; five searches; maximum service call
6,520 µs, probe 4,662 µs. Full ten-player performance, arbitrary custom
shape aliases, graphical evidence and long-duration generated-world
qualification remain outstanding.
