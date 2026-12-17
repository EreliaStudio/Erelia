# World assembly and exterior roads

WorldTerrain resolves the seeded island layout and biome samplers before chunk
requests. The server and Content Studio reserve space for the town, pair
airports on neighboring islands, place adjacent-world portals with feasible
approaches, and select supported camp and dungeon entrances. The island planner uses column metadata.
Dungeon interiors use separate empty rectangles inside the same finite World.
Only the occupied cells, reserved columns, and travel destinations are needed
before streaming starts.

## Content

- World height is limited to 256 voxels. The three-island example uses a
  512 by 512 footprint to leave space for the town and airport approaches.
- Set `camps` in the World editor. Each camp uses a seeded, constrained 2 by 2
  arrangement of four authored modules. Every layout contains a watch post,
  shelter and provisions. The repeated module occupies opposite corners.
- Minor and Grand Dungeon references resolve under `content/dungeons`.
  Each definition specifies a room count including the last room, a pool of
  compatible rooms and an end room. The generator adapts 7 by 7 room shells
  to a connected grid with reciprocal three-wide doorways and guarded corridors.
  The gate is separate from the room count. Layouts with at least seven rooms
  include a loop. A breadth-first search places the end room at maximum graph
  distance from the entrance. The current kit assumes solid floors and reserves
  the central three lanes for doors on each wall.
- Airports are independent of town level. A supported pad identifies the
  construction site. Press F nearby to activate both buildings, then F on
  either side for instant travel. Walk through a dungeon gate to enter or
  leave. Arrival is two cells away from the destination trigger.
- With no enemy system, F at a camp or in the last room records completion.
  The server resolves the interaction from the observed position. Requests
  carry no site ID, coordinates or destination. Grand Dungeon completion opens
  the next World for all players. Ordinary local transfers do not unlock it.

## Dungeon entrances

Each minor dungeon reserves a 32 by 32 fort. The Grand Dungeon reserves
a 64 by 64 castle first, before fitting the smaller entrances. The
editable `dungeon-fort` and `dungeon-castle` prefabs include the trigger
in the courtyard. The three-wide north aisle connects the outside road
pad to the trigger. Returning from the interior places the player two
cells in front of the trigger, facing the exit. The separate seven-cell gate
still belongs to the interior room kit.

Run `python3 tools/build_dungeon_entrances.py` to rebuild both prefab
files from the authoring script. This replaces edits made to those files.
The server and Studio load the checked-in JSON directly.

A stone foundation can cut or fill up to 12 voxels inside the parcel.
Every column needs solid ground and the exterior landing must be level.
On compact non-coastal islands the generator blends a headland into the
terrain for each required entrance type before placing airports or portals.
A requested building that cannot fit produces a placement error. For tiny
Studio previews, reduce the minor count and disable the Grand Dungeon.
These options apply to the preview only.

## Progression portal placement

Portal candidates retain their biome-selected prefab, supported natural
footprint, safe arrival and five-wide external landing. All four rotations
are ranked toward the local route anchor and tested with the same detailed
road planner used for construction. The first step away from a portal
must follow its authored outward direction, and the same rule applies
when replaying or joining a road. The immutable anchor is the actual
first Guild Hall access for towns, or the initial spawn for cityless worlds.
A remote island is eligible only through an allocated airport pair and a
supported local path from its parent airport to the reachable network.
No ground route is searched across island boundaries. Airport access pads
are five cells wide, supported at the authored floor height and entirely
outside the building footprint. Both placement and construction preserve
the pad grade, including when a three-wide secondary road meets it.
The authored path from arrival to the exterior must also have solid floor
and standing clearance. Proven centerlines are retained without publishing
any road. On activation, the road network first revalidates a matching
path across the graph of compatible proof segments against current
obstacles, island boundaries, landings and saved profiles; if it is no
longer usable, it searches for an alternative. Reserved profiles also
constrain the grading of new secondary roads without publishing the
future roads. Every airport link serving a progression route uses five-wide
ground approaches; unrelated secondary connections remain three cells wide.

The seeded placement search starts around the immutable road anchor
and allows up to 8,192 geometric samples and 96 detailed route-planner
calls. It prefers the configured separation, tries
alternative disjoint pairs when needed, and reports a failure when no
viable pair is found within the budget. The proof checks full-width pads,
ramp rows and compatible shared surfaces. The selected columns are kept as
exclusions for later exterior sites and city parcels; they do not activate
roads or air travel. Road construction still follows the saved progression
and the actual current town access. An exhausted search is not proof that
the terrain has no possible layout.

The portal layout and the airport-first site allocation can change
coordinates compared with older generator versions. Use a fresh database
when testing this revision; existing absolute player coordinates and saved
road history are not migrated by this change.

## Roads

The layout graph samples up to 128 by 128 points. Its corridors guide a
bounded search for supported flat landings and straight 45-degree flights.
The detailed pass checks each lane against natural heights and the three-cell
earthwork limit. Separate islands have separate trees. The planner connects
new branches to existing landings, preserves compatible profiles and reports
unresolved connections. It never substitutes a bridge.

The coarse search charges five horizontal voxels per vertical voxel in
either direction. The detailed search uses costs of 10 for a cardinal step,
14 for a diagonal, 24 per voxel of ascent or descent and 24 for a turn of
at least 90 degrees, plus local earthwork. It checks both outside corners
of a diagonal sweep. Curves only adjust level stretches, keep ramp and
portal endpoints fixed and must pass a full width and grade replay before
replacing the original path. Flights remain aligned to the four slope meshes.

Main roads are five cells wide and branches three. Flat surfaces change from
dirt to stone at Guild Hall level two. The server rebuilds the overlay from
the saved city, unlocked Worlds and ordered site events. Camp roads are built from the beginning, without marking camps complete. Minor and Grand Dungeon branches are added only after their own completion events. Remote camps connect to their local road tree; this does not activate airport transport or build roads across the void. Locked exits reserve their local approach before town growth.
Only the shared prefix up to the last active junction is published. The
initial town approach reserves the future Hall footprint. Construction and
upgrades preserve committed road and local access profiles; a new town gate
joins the existing network without moving its roads. The live server prepares
world metadata on a worker from a private state snapshot; reciprocal layouts
must be ready before entry or transfer.
Concurrent requests for the same world share a preparation task. Terrain
workers read a snapshot of the patches. Changed chunks are unloaded, remeshed and recooked for collision.
Natural prefab placement excludes the entire road footprint across seams.

## Town walls

Rigid wall modules sit on the highest terrace under their centerline.
Stone fills the space down to the local ground beneath solid base voxels.
Gates keep the road grade. The planner tries alternative enclosures for
wide or oblique crossings. A straight opening up to 15 voxels wide can
receive a lintel between existing supports, with four clear voxels above
the highest crossing lane. Unsupported openings stay visible in the wall
metrics and produce a warning. A wall must never close a road or portal.

## Verification

Run the following from the project root after installing the SQLite extension
and importing the project.

    godot --headless --script tests/world_assembly_test.gd
    godot --headless --script tests/road_route_test.gd
    godot --headless --script tests/site_allocation_test.gd
    godot --headless --script tests/city_wall_visibility_test.gd
    godot --headless --script tests/portal_table_test.gd
    godot --headless --script tests/portal_layout_test.gd

The portal layout test exercises narrow passages, alternate rotations,
multiple seeds, cramped layouts, paired and unreachable airports, and
city growth and cityless road connectivity. The integration test drives
a server observer at known interaction points.
For actual client movement, run the network suite. On a graphical desktop,
run the following explicitly to generate evidence.

    godot --audio-driver Dummy --script tests/world_assembly_capture.gd
    python3 tests/run_network.py godot --portal-only --visual

The first command renders game chunks with the client renderer for seed
`erelia`. It writes PNGs to build/world-assembly. The second records the
client walking between two flat fixture Worlds. Neither command runs during
normal world generation.


## Wild Coast

Select `world-4.json` in World Generation, choose First and enter the server
seed `wild-coast`. A fresh server using the bundled four-template pool and
that seed selects this template for floor one. Existing saved plans retain
their template selection. A seed alone cannot reproduce a different content
catalog. Test with a new database when changing room layouts as saved player
coordinates inside older dungeons are absolute.

This template spans 150 by 150 horizontal chunks (2,400 by 2,400 columns,
256 voxels high). The coastal option combines overlapping capes and a seeded
domain warp. The coastal terrain needs no additional headlands. The example has
12 camps, four minor dungeons of 7, 9, 10 and 12 rooms, and a 24-room
Grand Dungeon. The two 256-voxel examples use smaller room budgets.

    godot --headless --script tests/coastal_world_test.gd
    godot --audio-driver Dummy --script tests/coastal_map_capture.gd
    godot --audio-driver Dummy --script tests/world_assembly_capture.gd -- --coast

The test compares server and Studio placements before requesting any chunks.
It checks generated floor and headroom cells along every connection, drives
an authoritative observer across each local portal pair, and checks the
completed network. The graphical scripts use the completed preview with a
level-two town. The archive prioritizes a real road column in every coarse
terrain tile intersected by a constructed road, with deterministic selection
nearest the ordinary sample. This may visually widen narrow roads to the boundaries
of intersected sampling tiles; exact chunk geometry, progression and collision data
are unchanged. Natural prefab proxies are omitted on these priority tiles. The first projects site markers onto the Studio overview.
Numbers identify camps, D1 through D4 are minor entrances, G is the Grand
Dungeon, H the town and P the progression portal. The second renders exact
game chunks through the client renderer. Both write to `build/world-assembly`.
