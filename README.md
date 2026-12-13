# Erelia v0.0.10 — Exploration physics

For local Windows operation, see the [HOWTO guides](docs/how-to/README.md) for copyable startup, restart and diagnostic commands.

See [Account Server setup](applications/account_server/README.md) to start the account authority and provision game servers. The client starts with Login/Register; select an official server or add a registered private endpoint, then double-click or Join server. Leave server returns to selection without logging out. After authentication, the World panel shows the current World, the portal chain and local players. Global chat and commands remain server-wide.

## Tests

Run `python3 tools/install_sqlite.py` before importing with Godot 4.5.1, then run `python3 tests/run_network.py /path/to/godot`. The test runner launches a temporary account service and two actual game servers, tests accounts, session/ticket boundaries, authenticated multiplayer and shutdown. Use `--visual` on Linux with xvfb to capture real menus and exercise registration, login and private/official joins. The CI also validates the packaged Linux game server.

No public hosting readiness, email verification, account recovery, production readiness, terrain exploration is claimed.

## World configuration and persistence

The server loads `content/servers/official.json` beside the installed executable (source mode uses `res://content/`) or an explicit `ERELIA_SERVER_CONFIG`. It contains a seed override, a floor count (1–12 in this milestone) and `worlds_between_cities`. It no longer contains manually assigned floors. Every JSON definition under the sibling `worlds/` directory is a candidate. Floor 1 has a City, followed by N floors without a City; N=0 means every floor has a City. Every World definition can be selected for any floor. City presence is determined independently of the selected terrain template; the same terrain can be used with or without a City. The server sorts filenames and derives a deterministic selection from the server seed and floor identity; repeated templates are allowed. Each floor has independent progression and membership. World fixed seeds are optional; otherwise terrain seeds derive from server seed and floor ID. The old array catalog remains supported for v0.0.3 compatibility.

State is stored in `user://servers/<hash-of-server-id>/world-state.sqlite3`, or an explicit absolute `ERELIA_WORLD_STATE` path. Each game server owns its local database. SQLite rollback journal (DELETE), EXTRA synchronous mode, bound parameters, schema version, indexed account IDs and foreign keys protect the stored state. Runtime queries execute on worker threads with separate connections and a bounded busy timeout; the main thread applies changes only after successful storage. One request per session and one pending transition per account prevent conflicting operations. Do not run multiple simulations against the same database. Use SQLite's online backup API or stop the server before copying its database and associated journal files. The previous default JSON save is imported transactionally on first startup and retained as a backup. For a custom legacy path, set the SQLite path to the same basename with a .sqlite3 extension. Invalid state fails startup, not silent reset.

Godot SQLite v4.6 is pinned to the Godot 4.5 compatible upstream release. The installer downloads the native binaries and checks the pinned SHA-256 digest. Run it before opening the project; the exported ZIPs include the native library. Linux requires glibc 2.35 or later. This release bundles SQLite 3.49.1; WAL is deliberately disabled because of the upstream WAL-reset corruption bug (https://sqlite.org/wal.html#the_wal_reset_bug). Do not enable WAL until a corrected SQLite build is deployed and tested. Existing WAL databases from review builds are switched back to DELETE before accepting clients. Returning accounts are restored with a read-only indexed lookup. No extra database service is required. A cold headless editor import may crash at shutdown due to Godot issue #111048; use the CI command `godot --headless --editor --max-fps 30 --quit-after 600` to let extension documentation generation finish. The tests exercise contention with 10,000 offline accounts and an external SQLite write lock; this is not a full concurrent-player load benchmark.

New accounts enter World 1. A returning account restores its last unlocked World. The development travel button requests an adjacent unlocked destination; actual portals and spatial validation are future work. No client command can unlock a World. The server's internal `complete_grand_dungeon(world_id)` method is reserved for authoritative dungeon completion. A test-only source harness exercises it without adding a production bypass. There is deliberately no playable way to unlock Worlds until the dungeon system exists.

Network: `world.travel` takes only world_id. `world.catalog` broadcasts the configured chain and unlocked flags, `world.changed` goes to the affected player and `world.presence` only to members of that World. Existing chat and /players are global.

## Content Studio

Launch `EreliaContentStudio.exe` or `godot -- --content-studio`. Create or open an external content workspace. The Worlds tab authors reusable World files (ID, name, optional fixed seed, generator, dimensions, biome/prefab and dungeon references). The city interval is a single progression setting at the top of the tab. There is no manual server-floor editor. Seed and floor count remain host configuration fields.

The resolved plan is stored transactionally in SQLite before players connect. Restart restores the exact assigned definitions and flags, even if new templates are added or old ones edited. Changing the policy of an existing automatic server is rejected rather than silently regenerating its worlds; create a new database for a new progression. v0.0.3 saves migrate the unlocked prefix using the matching World IDs; no terrain existed in that release. Keep a backup. Earlier unmerged review configurations are not a supported release format.

Biome, prefab and dungeon references are still syntax-only until their respective editors and generators exist. City definitions will be authored separately; no City asset is required by a terrain template. No terrain rendering, live content deployment or game-state editing.

## Planned generation sequence

1. Generate the base terrain and biome distribution from the selected World definition.
2. If the floor has a City, select a City definition independently, reserve its footprint, flatten the terrain in that zone and place the City.
3. Place minor dungeon entrances, then the Grand Dungeon entrance, outside reserved footprints.
4. Place monster camps.
5. Place spawnable resources after structural placements, using the biome rules and excluding reserved footprints.

This is the agreed generation design, not an implemented terrain generator. Each stage will have deterministic random streams and validate placement against earlier reservations. City placement may modify generated terrain; the reusable terrain definition remains unchanged.


## Shape, Texture and Voxel authoring

The Studio has three additional tabs. Shapes store named slots and strictly convex planar polygons with normalized positions and UVs, using the original Sparkle fixture winding. Godot meshes reverse triangle winding for its clockwise front-face convention; vertical reflection reverses it again. The shape editor exposes individual polygons, slot assignment, numeric vertex/UV fields, duplication and removal; it is not a constructive-solid-geometry modeling tool. Middle-button drag orbits the preview, wheel zooms. Four yaw rotations and vertical inversion yield eight orientations.

Textures bind a rectangular region of a workspace PNG spritesheet, with bounded image dimensions and region validation. Voxels reference a shape and bind every declared slot to one texture and opacity. The shared runtime builders validate geometry and resolve references, triangulate surfaces by slot, and use nearest-filtered cropped textures. Sample cube/slab/slope/stair shapes are sourced from Sparkle revision 74a31532564978d18ab104cd668da05d8b5c1b3b; sample pixel textures are original procedural fixtures. The editor does not delete assets; changing slots of a referenced shape is rejected if the existing voxel would become invalid. All workspace definitions are external JSON; the sample workspace can be copied from the application.

Run `python3 tests/run_voxel_assets.py /path/to/godot` (add `--visual` on Linux with xvfb). Unit-cell preview geometry is not yet a chunk mesher, collision representation or a closed-volume validator. Prefab editing uses the same voxel definitions.


## Installed content distribution

The authoring workspace is the single source of truth. CI exports the game executables without embedded content assets and installs role-specific external `content/` directories alongside them. Keep these directories with the executables.

- Client: shapes, voxel definitions, texture definitions and PNG spritesheets.
- Game server: the exact same shapes and voxel definitions, plus server policy and World definitions. Future biome, prefab, city and dungeon generation data will be server-only. No texture definitions or images.
- Content Studio: full bundled example workspace, independent of the installed client and server.
- Account service: no gameplay content.

`shared/content_root.gd` resolves installed content relative to the executable, independent of working directory. Server-side geometry resolution does not load texture files; presentation resolution does. A content manifest lists SHA-256 digests of installed files and a common revision derived from shapes and voxels. CI checks the actual exported PCK directories and installed files. Client/server network revision negotiation and deployment of custom content are later milestones. The manifest is a consistency check, not an anti-cheat or signature mechanism.


## Prefab authoring

Prefabs are sparse voxel volumes with integer dimensions, an integer anchor and cells that reference a voxel ID and orientation (0–7). No shape or texture geometry is duplicated. The server resolves a placement by rotating cell coordinates around the anchor and composing the horizontal orientation with each cell's existing vertical flip. Absent cells preserve existing terrain. Explicit `air` cells carry a terrain removal instruction (orientation 0); the future terrain integration must apply this instruction as a deletion. Placement policy, biome distributions, collision and terrain integration are future work.

In the Prefabs tab choose a voxel in the texture-icon palette, its orientation and the active Y layer. Hide upper layers to expose the construction plane. Left click on the construction plane to place/replace a cell, right click to erase, middle drag to orbit and wheel to zoom. Editing is explicitly layer-based, not surface-face placement. Set dimensions and anchor with Apply, or use Pick voxel / Ctrl-left click to choose the nearest visible occupied voxel as the anchor. Coordinates may also select an empty pivot if desired. The anchor's Y is the destination reference; cells below it receive negative relative offsets. The cyan marker identifies the anchor; Air (carve terrain) cells show as violet wireframes. Shrinking never deletes cells. Undo/redo stores up to 64 changes, not whole-volume snapshots. Shift-middle drag pans the camera. The four horizontal prefab previews rotate around the anchor and are read-only except at 0 degrees. Save writes a validated external JSON asset. Dimensions are freely configurable positive integers within the Vector3i representation. No fixed occupied-cell limit or 256 KiB prefab-file limit. Large assets are bounded in practice by memory, rendering performance and floating-point coordinate precision. The sample cottage, tree and rock use the demonstration voxel palette, including solid wood, stone and foliage cubes. Prefabs use compact JSON; ordinary configuration files retain the shared 256 KiB limit.

Prefab JSON is included in server installation packages, never client packages. Server validation resolves geometry without requiring textures. Studio includes the sample prefabs. The current editor caches oriented voxel meshes and instantiates cells; it is not the final optimized chunk mesher. Run `python3 tests/run_prefabs.py /path/to/godot` (add `--visual` for screenshots).


## Biome authoring

The Biomes tab has a scrollable configuration panel with Relief, Strata and Prefabs sections, and a larger real 3D terrain preview. Edit Perlin FBM minimum/maximum height, frequency and octaves; ordered fixed/variable/infinite strata with weighted voxel choices and weighted or Perlin distribution; prefab rules with weighted choices, spacing, jitter, probability and allowed yaw rotations. The final infinite stratum fills the remaining finite depth. A fixed layer uses its minimum value; a variable layer samples an independent thickness noise. Each stratum selects one voxel per column, as in Sparkle. Invalid references and invalid weights are rejected.

The preview seed is independent of the saved biome. Generate uses current unsaved parameters; change seed or select Random, choose a finite preview region and height, orbit, pan, zoom or cut at a Y level to inspect strata. Terrain uses actual voxel meshes and textures; prefab placement maps its anchor to the first free cell above the terrain and applies solid replacements and explicit air carving. All occupied/carving cells of a candidate must fit within the region; overlapping prefab placements are rejected. The generator is shared, texture-independent and deterministic for a fixed seed, region, configuration and asset revisions. Global coordinates are used for terrain sampling; cross-region prefab arbitration uses a deterministic local priority and a bounded halo.

Forest, Highlands and Meadow are example biome definitions. Biome files are server-only in installed gameplay packages. Studio bundles all sample assets. The game server now generates and streams terrain on exploration entry. Run `python3 tests/run_biomes.py /path/to/godot` (add `--visual` for screenshots). This finite preview is not a production chunk mesher; generation currently runs synchronously on request.

## Sub-biomes

A biome may reference reusable biome definitions with relative weight, frequency and approximate transition width in voxels. The base biome has weight 1; each child competes with coherent noise and weight bias, not guaranteed area coverage. A validated acyclic graph propagates normalized influence from parents to children, blends elevations, chooses dominant strata and scales prefab probability by influence. Zero weight disables placement influence. Existing files without `sub_biomes` remain valid. The Studio adds a Sub-biomes section and optional diagnostic biome colors. Forest-region, Highlands-region (nested) and Meadow-region are actual generated examples. The runtime streams finite world terrain generated from these assets; city, dungeon and resource generation remain future work.


## Authoritative world streaming

Adapted from Sparkle's WorldStreamingSystem, WorldObserver, ChunkInterest and ChunkRequester (revision 74a31532564978d18ab104cd668da05d8b5c1b3b). Worlds use the persisted generation template and seed. New sample plans use the three composite biome assets; existing plans keep their saved template, including flat generation. A multi-root World uses the first biome as a base and coherent alternatives at default weight 1, frequency 0.025 and transition 6; world-level prefab lists supplement the relevant biome using default rules. Those policy defaults are provisional. City, dungeon and resource flags are not yet generation passes.

Chunks are 16 × 16 × 16. The server derives an observer's desired coordinates from authoritative position (default radius 2 horizontally, 1 vertically), unions requests per world, prioritizes nearer chunks, runs at most two generation jobs globally, retains completed chunks only while needed, and streams up to three new chunks per observer per tick with backpressure. Obsolete results are discarded; failed generation is retried after one second while still desired. Generation samples global coordinates and arbitrates overlapping prefab candidates by deterministic priority over every occupied or carving cell. A halo covers all possible direct competitors, so independent chunks match a whole-region generation with the same world bounds. Losing candidates are not reconsidered; this may leave gaps. No generation seeds, biome definitions or prefab files are transmitted.

The client compares a digest of its installed shape and voxel files with the server, then decodes compressed little-endian uint16 cell codes (0 = air, 1 + voxel_index*8 + orientation), renders actual installed voxel meshes and releases unloaded chunks. Incoming requests remain capped at 4096 bytes; server notifications allow 16384 bytes. Player snapshots are scoped to the current world and transmitted chunks. A fixed 20 Hz server step accepts bounded movement input, expires stale input, implements gravity, jumping and one-cell stepping against native swept capsule collision against shared oriented voxel triangles, and blocks movement into unloaded terrain. Players cannot submit positions. The server sweeps a capsule against native static triangle colliders in an isolated physics space per world. The client uses identical triangle data for camera obstruction and collider-only rendering. Grounded positions are checkpointed every five seconds and on normal disconnect; reconnect validates saved ground and falls back to spawn. Crossing below Y=-6 respawns at the initial spawn. There is no client prediction, terrain editing, avatar customization, three-Hero party or physical portals yet. Client camera supports F5 first/third person and F7 collider-only rendering, with ZQSD/WASD, space, middle-drag and wheel. Chat and Worlds remain in a separate tab.

Validation uses real authenticated clients, shared chunk payloads, content mismatch rejection, movement and player visibility, exact load/unload interest delta on a real flat-world server, disconnection cleanup, cross-world/server isolation and actual Godot screenshots. Rendering now uses per-chunk material-grouped surface meshes. No load or frame-time benchmark has been performed. No production capacity claim or native Windows execution verification.


## Exploration physics

The server uses Godot PhysicsServer3D swept capsule motion against per-chunk static triangle meshes in separate World3D spaces. Shape orientation and winding match the existing visual mesh builder. Visual and collision geometry are independently meshed using Sparkle's Outer/Inner shell classification and convex polygon difference, with UV interpolation and material opacity rules for visuals. Adjacent loaded chunks are re-meshed on load and unload, so common boundary polygons are clipped as well. Unknown neighbors are treated as air for meshing only; server motion still requires known nearby chunks. During streaming, the client can temporarily have fewer neighbors than the server. Physics uses no textures, AABB-only approximation or per-voxel rigid bodies. Loaded-region checks prevent entering unknown terrain. Step height is provisionally 1 m (retaining v0.0.9 block climbing), floor limit 50 degrees, ground snap 0.27 m. The existing 20 Hz simulation now runs in physics callbacks; player snapshots are published at 20 Hz, rendered with interpolation (no speculative movement prediction).

F7 changes the camera visibility mask to layer 2, showing only the actual collision triangle surfaces and capsule collision volumes, with no textures or player labels; F5 toggles first/third-person camera. The third-person camera sweeps a small sphere with a ray fallback against the same streamed collision triangles. The local capsule is hidden in first person. Streaming radius can be configured at server startup via ERELIA_STREAM_RADIUS_XZ (1–4, default 2) and ERELIA_STREAM_RADIUS_Y (1–2, default 1). Existing databases add a separate player_positions table without changing saved progression or the players schema. Only grounded positions are persisted, with a five-second checkpoint interval and normal-disconnect checkpoint. Travel clears the previous position transactionally. Abrupt termination may lose recent movement. Falling below Y=-6 returns the player to the initial spawn; a real activated-respawn-point system is a later feature.

Collision volumes are surface meshes, not general solid-volume validation for arbitrary authored nonclosed shapes. Characters collide against terrain but not each other. No production capacity or Windows-native runtime claim.


### Independent collision shapes and occlusion

A Shape may declare an optional `collision_shape` reference (e.g. `shapes/cube.json`). If omitted, its own polygons are used. The referenced asset is direct geometry, not a recursive alias. Its slots and UVs are irrelevant to physics. The Shapes editor allows selecting that reference and previewing collision geometry. Both assets remain in the shared content catalog and revision digest. The visual mesh uses the original shape and voxel's material bindings. Both pipelines classify each oriented polygon as Outer when it lies on a cell boundary, otherwise Inner. Only Outer polygons are clipped by opposing Outer polygons of adjacent loaded voxels. Partial overlap leaves visible fragments; Inner faces are retained. The visual pipeline follows Sparkle's declared opacity and matching material rule; the collision pipeline treats every collider surface as opaque. The algorithm is adapted from Sparkle `src/voxel/occlusion/algorithm.cpp`, `src/voxel/shape.cpp` and `src/voxel/mesher.cpp`.

The exploration HUD reports loaded terrain visual and collision mesh triangles separately from Godot's visible frame primitive count (which can include avatars and other visible geometry). Tests assert actual visual meshes, physics triangle arrays and debug meshes against exact expected counts, including 12 for a cube, 20 for adjacent cubes, 22 for cube/slab, 3072 for a full isolated chunk, 2560 with one full adjacent chunk, and zero when fully surrounded. The counts are not GPU fragment or occlusion-query measurements.

Collider-only rendering uses the same scene lights and ambient environment as the textured terrain. Triangle outlines are computed from barycentric UVs in a lit material; they do not add geometry. The graphical physics course compares a fixed view with directional lighting enabled and disabled, asserts a meaningful pixel difference, and saves both views as evidence. No artificial camera-space light is used.


## v0.0.11 — Floating worlds

New world templates select the `floating` generator. Its version-one settings are `islands` with integer `count` (1–9), `altitude`, `depth`, `relief`, and `roughness` (0–0.35). The world dimensions must leave room for the void, rock volume, relief and vegetation. All shipped world templates use floating islands. The flat and biome generators remain available for development fixtures. There are no deployed legacy servers; no terrain migration is provided. Saved floor plans remain authoritative across ordinary restarts.

The deterministic island layout uses seeded elliptical regions on a grid, with per-island center/size variation and Perlin-distorted outlines. Each terrain column has a top and tapered underside; no world-size voxel array is generated. The biome graph supplies the strata and local relief, combined with a low-frequency world relief field. An initial spawn clearing is reserved and its inner four meters flattened. A limited set of top-surface transitions replaces supported grass/stone cubes with oriented slopes or half blocks. Steep cliffs remain. Prefabs use global arbitration and are rejected if their footprint enters the void, spawn clearing or below the island underside, or if their anchor is not full-height. Other authored materials keep their original top geometry.

The Worlds editor supports island settings and a whole-world overview, using a bounded sampled terrain envelope from the actual column sampler, with biome colors and a spawn marker. It is not a full-resolution voxel or prefab preview; the actual client continues to render streamed full-resolution chunks with the v0.0.10 occlusion and physics pipeline.

The first island contains spawn; separate islands are not yet connected. Roads, cities, actual portals, dungeons and resource generation remain future stages. Falling into the void retains the existing initial-spawn recovery.
