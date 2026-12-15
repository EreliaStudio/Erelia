# World assembly and exterior roads

WorldTerrain resolves the seeded island layout and biome samplers before chunk
requests. The server and Content Studio reserve space for the town, place
adjacent-world portals, select supported camp and dungeon entrances, and pair
airports on neighboring islands. The island planner uses column metadata.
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
  compatible rooms and an end room. The first format uses 7 by 7 rooms with
  aligned west and east openings. The linked gates are separate from the room
  count. Only the final room needs no east opening.
- Airports are independent of town level. A supported pad identifies the
  construction site. Press F nearby to activate both buildings, then F on
  either side for instant travel. Walk through a dungeon gate to enter or
  leave. Arrival is two cells away from the destination trigger.
- With no enemy system, F at a camp or in the last room records completion.
  The server resolves the interaction from the observed position. Requests
  carry no site ID, coordinates or destination. Grand Dungeon completion opens
  the next World for all players. Ordinary local transfers do not unlock it.

## Roads

The layout graph samples up to 128 by 128 points. Its corridors guide a
bounded search for supported flat landings and straight 45-degree flights.
The detailed pass checks each lane against natural heights and the three-cell
earthwork limit. Separate islands have separate trees. The planner connects
new branches to existing landings, preserves compatible profiles and reports
unresolved connections. It never substitutes a bridge.

Main roads are five cells wide and branches three. Flat surfaces change from
dirt to stone at Guild Hall level two. The server rebuilds the overlay from
the saved city, unlocked Worlds and ordered site events. A changed gate or
new backbone can reroute a branch. Terrain workers read a snapshot of the
patches. Changed chunks are unloaded, remeshed and recooked for collision.
Natural prefab placement excludes the entire road footprint across seams.

## Verification

Run the following from the project root after installing the SQLite extension
and importing the project.

    godot --headless --script tests/world_assembly_test.gd
    godot --headless --script tests/road_route_test.gd
    godot --headless --script tests/portal_table_test.gd

The integration test drives a server observer at known interaction points.
For actual client movement, run the network suite. On a graphical desktop,
run the following explicitly to generate evidence.

    godot --audio-driver Dummy --script tests/world_assembly_capture.gd
    python3 tests/run_network.py godot --portal-only --visual

The first command renders game chunks with the client renderer for seed
`erelia`. It writes PNGs to build/world-assembly. The second records the
client walking between two flat fixture Worlds. Neither command runs during
normal world generation.
