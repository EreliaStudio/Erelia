# Entities and characters — preliminary architecture

**Status:** proposal for maintainer approval, 2026-12-17. [ERE-33](https://linear.app/erelia-studio/issue/ERE-33/deliver-v0014-authoritative-entities-and-modular-characters) · [Functional specification](https://github.com/EreliaStudio/KnowledgeBase/blob/1bbf43155cafed72c64ec49101cbad19b606de46/Projects/Erelia/Features/P14-EntitiesAndCharacters.md). Base 01d14a9a4a359f3382d8209efa9a2ab18f924695. No executable implementation is approved by this document.

## Existing contracts to preserve
- `world/player.gd` represents an authenticated account and saved World/location; `exploration_observer.gd` currently owns one Motion, input queue, authority epoch and chunk interest. `exploration_stream.gd` simulates at 60 Hz and publishes at 30 Hz, with occupied chunk buckets and backpressure. Do not construct a second simulation loop.
- `shared/character_motion.gd`, `movement_input.gd`, client prediction and remote interpolation remain the movement implementation. Current avatar render is a capsule. `character_geometry.gd` retains capsule dimensions for collisions/debug.
- WorldRegistry/ServerState persist World membership and player location. World transfer is authoritative and transactional. Runtime entity IDs are not account IDs, persistent roster IDs or save keys.
- Prefab, shape, texture and voxel definitions already have validation, content workspace and distribution. Reuse these contracts and native Godot animation; no generic ECS, entity inheritance tree or new engine.

## Dependency and lifetime model

```mermaid
flowchart TD
  Account[Player / session] --> Obs[Exploration observer]
  Obs --> Entity[Runtime entity]
  Registry[Entity registry] --> Entity
  Entity --> Def[Entity definition]
  Entity --> Motion[Existing CharacterMotion]
  Stream[Exploration stream] --> Obs
  Stream --> Registry
  Stream --> Rep[Entity replication]
  Rep --> Client[Client entity views]
  Client --> Rig[Shared presentation rig builder]
  Studio[Content Studio] --> Rig
  Rig --> Model[Model and part assets]
  Def --> Model
```

EntityRegistry owns every live entity; ExplorationObserver holds a reference to its controlled entity, and owns the client-specific input/interest/epoch state. The entity owns **one** authoritative transform/motion. Stationary fixture NPCs/monsters need no continuously stepped collider or AI. No second stored copy of an avatar transform. Registry mutation happens on the simulation/main thread. Content definitions are validated before publication and not mutated at runtime. Motion/presentation lifetimes are independent.

### Proposed modules and public contracts (typed GDScript; review draft)

1. `shared/entities/entity_definition.gd` (RefCounted)
   - Fields: `id: String`, `kind: String` (hero/npc/monster), `model_id: String`, `display_name: String`.
   - `static func load_file(path: String) -> Dictionary` returns validated definition/error using existing content loader conventions; `static func validate(value: Variant) -> String`.
   - No stats, combat or arbitrary scripts. Validate bounded identifiers and known kinds; resolve references with role-specific catalog validation. Hero body collision unchanged.

2. `applications/server/world/runtime_entity.gd` (RefCounted)
   - Read-only-by-contract identity `id: String`, `definition: EntityDefinition`, `owner_account_id: String` (empty for server-owned fixtures); mutable `world_id: String`, `position: Vector3` (computed from motion when present), `facing: float`, `motion: CharacterMotion` (nullable for stationary entities).
   - `func close() -> void` disposes owned motion exactly once; IDs allocated by registry, not client. No network socket, scene presentation, persistent inventory or player roster.
   - World changes keep the ID while resetting movement/control epoch; ID is never reused in the same server lifetime. Reconnect creates a new runtime lifetime, restored through existing account location save. Store a portable model/definition ID, not NodePath.

3. `applications/server/world/entity_registry.gd` (RefCounted)
   - `_entities: Dictionary[String, RuntimeEntity]`, `_next_id: int`; server process-scoped IDs with monotonic counter encoded as strings.
   - `func spawn(definition: EntityDefinition, world_id: String, position: Vector3, owner_account_id: String = "") -> RuntimeEntity` (nullable on validation failure).
   - `func get_entity(id: String) -> RuntimeEntity`; `func remove(id: String) -> void`; `func in_world(world_id: String) -> Array[RuntimeEntity]`; `func close() -> void`.
   - Spawn/transfer must validate readiness and supported position using existing ChunkStore collision/spawn resolution before becoming visible. Registry is not a terrain loader. Build spatial buckets once per publication from live ready entities, as current player publication does; no persistent spatial index until measurements demonstrate need. Fixtures deterministic per active World, created once with bounded configured anchors, removed when world is retired. Recreated on activation; no mutable fixture persistence yet.

4. **Existing** ExplorationObserver / ExplorationStream
   - Observer gets `controlled: RuntimeEntity` instead of owning separate Motion; retain current public input queue, acknowledgements, epoch, chunk interest, spawn scheduling. Existing motion accesses delegate to entity state during migration, remove duplicate storage.
   - Stream creates/destroys control binding with the authenticated session; only that binding receives input. No client spawn or arbitrary entity ID in movement request. On transfer, validate/persist first then update entity location and epoch atomically on simulation thread; leave/failed enter cleans entity and observer exactly once. Existing recovery and checkpoint rules remain.
   - One registry owned by ExplorationStream for its lifetime (World ID partitions it). Existing simulation iterates ready controlled entities via their observers, not all static entities. Future AI can use same Motion with a different input source, but not implemented here.

5. `applications/server/world/entity_replication.gd` (RefCounted)
   - `func publish(registry: EntityRegistry, observers: Dictionary, tick: int, send: Callable) -> void`; `func reset(session: RefCounted) -> void`; `func forget(session: RefCounted) -> void`.
   - Retain local prediction envelope and its epoch/ack/tick/vertical/grounded. Migrate remote avatars to entity IDs, not display labels. Use an ordered visibility add/remove event with definition/model, label, initial transform, facing and per-observer epoch; bounded transient motion batches with tick, epoch and transforms keyed by ID. Scope by World and sent chunk interest; never publish account ID. Visible stationary entities send no unnecessary motion.
   - Reliable WebSocket ordering: update sent visibility only after enqueue; if blocked, recompute next service pass, not an unbounded queue. Motion drops when congested as current snapshots do. Reset clears old membership. Client discards wrong epoch/tick and unknown transforms; visibility add is idempotent and removal releases one view. Split messages within actual protocol size limits, cap publication work; no truncation that looks like a complete visibility snapshot. Existing client/server must be migrated together; retain legacy players fields only during a coherent migration slice if needed by integration tests, then remove redundant remote stream. Upgrade boundary must report incompatible build/content revision rather than silently misrender.

6. `shared/entities/model_definition.gd` (RefCounted)
   - `static func validate(value: Variant) -> String`; `static func load_file(path: String) -> Dictionary`.
   - Versioned JSON: model ID, positive bounded voxel pitch (metres), named parts with parent, local pivot/offset and existing prefab/voxel-volume reference, named sockets bound to parts with local transform, approved animation resource/clip references. Validate single rooted acyclic hierarchy, unique names, finite transforms, bounded geometry and valid referenced assets; explicit air not rendered. Terrain voxel size remains 1 m; models independent fine pitch. Prefer reuse of prefab mesh building per rigid part; cache immutable meshes by model/part/content revision. No collision geometry from animated parts.
   - Animation workflow: native AnimationPlayer with original idle/walk clip(s), optionally a small declarative pose fixture generated from authored metadata. Exact interchange/authoring UI dependent on approval and existing builder compatibility; avoid arbitrary imported executable scripts. Default pitch and precise proportions are trial parameters, not gameplay constants.

7. `shared/entities/model_view.gd` (Node3D, graphical consumers only)
   - `func configure(definition: ModelDefinition, content_root: String) -> String` (error or empty); `func set_motion_pose(moving: bool, facing: float) -> void`; `func set_attachment(socket_id: String, model_id: String) -> String`; `func clear_attachment(socket_id: String) -> void`.
   - Build rigid Node3D hierarchy with native animation; meshes built once, transform animation only. Shared by game and Content Studio, never loaded by headless entity simulation. Attachments are presentation fixtures, no inventory or weapon stats. Use fixed collider/debug layer from existing character geometry, independent of rig.

8. **Existing** client ExplorationView plus `applications/client/entity_view.gd` if needed
   - Map runtime IDs to one graphical instance and existing RemoteMotion interpolation state. Local Hero uses current predicted transform and camera; first person hides only controlled visual. Labels are presentation, never identity.
   - On visibility event add/update/remove, on reset clear old views and interpolation; leave frees nodes. Model resolves against installed asset catalog; invalid/missing assets rejected during content validation, with explicit diagnostic rather than silent invisible entities.

9. **Existing** Content Studio and installed content tooling
   - Entity/model panel(s) following existing editor patterns; create/load/save validated definitions, select part volume references/pivots/parent/sockets and preview idle/walk + attachment. Reuse model validator and view. Round-trip save/reload fixture. No full modeling/animation editor.
   - Client ships visual assets and model IDs; server ships only gameplay definitions/spawn fixtures and shared collision/geometry data already required by terrain; Studio ships all. Extend manifest/revision contract to bind referenced gameplay/visual definitions without shipping textures server-side. No live reload.
   - Fixture spawns use finite content configuration with stable authored anchor semantics (e.g. validated safe positions near spawn) and bounded search. No biome population algorithm. If no valid position, report diagnostic, do not spawn inside terrain or void.

## Integration, test and review gates

| Story | Check |
|---|---|
| Lifecycle and control | Unique IDs; owner authorization; deterministic finite spawn/cleanup; same-name players; no motion leak; existing reconnect/location/portal tests. |
| Replication | Real two-client and late observer; interest leave/re-entry; World change; backpressure and bounded packets; no stale epoch, duplicates, unknown IDs or account identifier disclosure; prediction convergence. |
| Rig and presentation | Hermetic validation tests for cycles, missing parts, invalid pitch, socket references; cached meshes; idle/walk and attachment; collider-only mode, first-person and animation independent of authoritative collision. |
| Authoring | Save/reload, invalid references, preview, external content install and client/server role separation. |
| Integrated demo | Hero, NPC and monster on actual server terrain; two-client observation and portal/reconnect; existing account, physics, world, chunk, city and portal regression; metrics at 2 and 10 clients with finite fixture entities. Capture actual client and Studio only on explicit request. |

## Self-review
- Avoid new ECS or simulation event framework. RefCounted runtime records and native Godot scenes suffice, and existing movement predictor/interpolator stays authoritative for exactly the same roles.
- Separate simulation and render assets, local input epoch and runtime lifetime. Do not use display name as key or write a second position cache. Static NPCs need no per-tick physics. Rebuild occupied buckets on existing snapshot schedule before introducing a complex index.
- Most risk is in network transition and observer ownership/portal teardown. Integrate in reviewable Stories with compatibility tests. Do not let late membership deltas or skipped motion batches leak views. Account persistence unchanged; future roster persistence not prematurely modeled.
- Contract requires approval; exact content schema, public signatures, packet envelope and visual trial remain provisional. No API is committed as code. No tests run for this documentation-only proposal. Existing performance qualification gaps remain.

## Superseded revision: Blockbench-first creature presentation (2026-12-17)

Superseded on 2026-12-18 by the native-first revision below. The glTF loader,
Blockbench validation gate and creature format described here are not part of
the target and are scheduled for removal.

The maintainer requested external Blockbench authoring, native Godot animation,
per-element proportions, accessories and a playable, visibly animated Hero.
This supersedes the proposed voxel-part renderer and in-Studio animation
authoring. No custom animation engine, AI, combat, or roster is introduced.

- Creatures are authored as self-contained glTF/GLB scenes with uniquely named
  rigid transform nodes, child geometry, pivots, and native transform animation
  clips. Use metre units and +Z forward. Keep animated node scales unkeyed when
  those nodes are intended to be resizable. The initial reference asset is an
  original programmatically generated glTF fixture, not a Blockbench export;
  the external Blockbench round-trip remains a separate validation gate.
- Creature JSON stores a relative model filename, node path → scale multipliers,
  named socket → node path, optional socket → accessory filename, and semantic
  state → animation name mappings. The Content Studio and client share
  `CreatureView`, which imports with GLTFDocument, validates paths/references,
  uses native AnimationPlayer, and never derives physics from the model.
  The editor supports preview, mapping imported clips and rescaling hierarchy
  nodes; mesh editing, animation authoring and rigging remain external.
- Runtime identities index client views. Full visibility snapshots use ready
  entities in the observer's streamed World/chunks and include ground/vertical
  and facing state. Large snapshots are split into ordered parts; only a complete
  snapshot replaces membership. Reconnects or World resets release old views.
  This first implementation retains the legacy event name and full visibility
  heartbeat instead of a separate delta protocol.
- The server creates bounded stationary NPC/monster demonstration fixtures near
  the World spawn when supported collision data is ready. Hero ownership,
  authoritative 60 Hz simulation, persistence, and input prediction are unchanged.
  Client selects locomotion animation locally; run is a presentation clip with
  no new movement-speed mechanic. The server ships no creature art.
- Client packaging includes `content/creatures`. The Studio ships the raw sample
  as embedded glTF text to permit the same runtime loader in an exported build.
  Editable workspaces store externally authored GLB files in the same folder.

Verification: native glTF/GLB import, limb articulation, scale propagation,
accessory attachment/removal, save/load, animation transitions and identical-label
entity visibility are covered by `tests/creature_test.gd`; existing real-network
tests use runtime IDs. Actual exported Studio verification, real Blockbench
authoring/export, and graphical multiplayer evidence are required before closing
the Epic. Full snapshot overhead and fixture retry costs should be measured.

### Development validation (2026-12-17)

Pinned Godot 4.5.1 and SQLite v4.6 were checked against upstream checksums.
Creature tests and physics/prediction regression passed on the pinned version.
Actual network exploration, world portal and restart scenarios passed on the
first draft revision. A ten-client flat-world prediction load with nominal
50 ms RTT and 5 ms jitter completed with 10/10 moving and 12 runtime entities,
minimum active simulation 59.995 Hz, worst active physics work p99 4.351 ms,
zero active overruns, and maximum settled divergence 0.000389 m. This is a
short headless development run, not a graphics benchmark or matched baseline.
The graphical X server cannot open a socket locally; a targeted PR evidence
job is configured for the requested native game/Studio captures and movement GIF.

To test a customized Hero in a packaged client, create a Content Studio
workspace, select the `hero` profile, adjust the model proportions or import a
replacement and save it under the same ID. Run
`python tools/package_content.py --creature-workspace /path/to/workspace`
after building the executables. Distribute that client package to all players;
server packages are unchanged. This is a static content release, not live
network transfer of arbitrary visual assets.

### Matched flat-world performance comparison

Same executable version, machine, ten players, six-second workload, nominal
50 ms RTT and 5 ms jitter; the base is merge commit `758aa5d`. Values are
short development checkpoints and include two stationary fixtures only on
the feature branch. After the first draft increased outbound payload substantially,
remote scene samples now use millimetre positions, centiradian facing and a
compact semantic locomotion code; local authoritative prediction remains unchanged.
Packets are split by a conservative maximum of twelve remote records rather
than measuring a second serialized copy on every publication.

| Metric | Base | First draft | Compact replication |
| --- | ---: | ---: | ---: |
| Active min simulation Hz | 59.992 | 59.995 | 59.980 |
| Active work p99 (ms) | 2.362 | 4.351 | 3.878 |
| Active overruns | 0 | 0 | 0 |
| Aggregate outbound B/s | 523868 | 847716 | 519952 |
| Peak active server RSS (KiB) | 143000 | 143484 | 143560 |
| Peak client process RSS (KiB, all 10) | 200100 | 224548 | 224460 |

The compact wire result meets the 60 Hz target and returns aggregate network
payload to approximately baseline in this test. CPU p99 and client memory remain
higher. This is not a GPU benchmark, sustained endurance test, or a claim that
all production Worlds have the same performance.

## Revision: Native-first model and clip authoring (2026-12-18)

The maintainer chose a clean native-first visual pipeline. This supersedes the
Blockbench-first revision, the glTF creature format and the external-tool
validation gate above. Blockbench and the GLB/glTF creature pipeline are removed
with no compatibility layer. Existing skinning, glTF import and Blockbench
workflows are not migrated.

The target is also a functional prototype for Sparkle's Model3D concepts. The
portable part is the data and playback semantics: Element, AttachmentPoint,
Animation and Animator. Godot provides rendering, scene nodes and input in
Erelia; a later Sparkle implementation can consume the same contract without
copying Godot classes.

### Native assets

- **Model**: a tree of rigid Elements. Each Element has a stable ID separate
  from its display name, an `anchor` rest transform, geometry pieces,
  materials/UVs and named AttachmentPoints. An AttachmentPoint has a local
  transform and may contain one child Element. A point with a structural child
  is presented as a joint; an empty point is a free socket. There is no second
  joint/socket data type.
- **Model root and parts**: each model has one geometry-less Model root at the
  ground origin. Moving or rotating it transforms the whole model while child
  anchors stay local; ground helpers translate it so the lowest visible
  rest-pose point reaches Y = 0. An AttachmentPoint child may be a linked part
  reference with a local instance ID. The part uses the same model format and
  its root anchor is its mounting pivot. Linked instances expand under the host
  with namespaced IDs; cycles, duplicate instance IDs and removal of a
  referenced part are rejected.
- **Geometry**: native parametric low-poly solids for the first contract include
  box, slab, tapered box/wedge, cylinder, cone, pyramid, n-sided prism and
  low-poly sphere. Extruded planar profiles and planarity-preserving face edits
  are deferred to ERE-85. Elements remain rigid. Skinning, IK, freeform imported
  meshes and per-model collision geometry are out of scope. Collision and
  navigation profiles stay separate from visual models.
- **Textures**: forms carry authoring base colours for preview and baking. A
  textured model references one albedo atlas under `textures/models/`; the
  Studio lists, imports and selects files from that folder, while editing
  happens externally. UV slots stay stable across non-topology edits.
  `Bake texture` generates an atlas from the authoring colours; duplicating a
  model with another texture produces a variant while preserving
  Element/AttachmentPoint IDs and clip compatibility. There are no per-part or
  per-species colour overrides in the runtime.
- **Clip**: an object-independent sequence of chronological steps. A step may
  address AttachmentPoint rotation (quaternion), Element translation and
  Element scale. Interpolation uses Sparkle's Linear, Quadratic, Cubic and
  Logarithmic time curves. Compiled channels are derived and are not stored as
  a second source of truth.
- **Playback set and appearance**: a clip does not know whether it is the
  default and has no intrinsic exit. Default/exit selection, concurrent-clip
  compatibility and Erelia semantic state bindings (idle, walk, run, jump, fall,
  land) belong to a separate appearance or playback profile. The appearance
  references a model, proportion multipliers, accessories on free points and
  clip bindings. Proportions are applied outside clip-driven scale so animated
  scale never erases actor proportions.

### Runtime

- One shared native loader, validator and clip player serves Content Studio and
  the game. Native clips sample channels onto Element and AttachmentPoint
  transforms using Sparkle Animator rules: the default loops; one-shot clips
  finish and start their exit; starting a clip captures the current pose for
  channels whose first key is after t=0; disjoint clips may run together and
  overlapping target ownership is rejected explicitly.
- Native actor presentation does not use `GLTFDocument` or `AnimationPlayer`.
  The old creature loader, bundled `hero.gltf` and the old `creatures/*.json`
  format are deleted, not adapted. The presentation controller, proportions,
  free-point attachments, first-person visibility and collider behavior remain
  Erelia client concerns.
- Models, clips, appearances and `textures/models/` are client-only content.
  The server carries appearance/model identifiers and never opens or packages
  visual files. `monsters/<id>.json` is duplicated in both client and server
  packages: the server reads species/behaviour and other non-visual gameplay
  data, while the client resolves the appearance from its own copy.

### Content Studio ownership

- **Modeling** owns native models: geometry, Elements, base materials, UVs,
  texture bake/selection and AttachmentPoints. It includes a temporary preview
  of proportions and attachments but does not write actor proportions or
  animation keys.
- **Animation** owns reusable clips, key/step editing and playback preview. The
  timeline is a derived per-target view over steps. It never edits geometry.
- **Actor appearance** is `appearances/<id>.json`: a model reference,
  proportions, playback set and semantic states. It is shared by Hero/NPC
  bindings and Monsters; it is not a geometry, texture, artifact or clip editor.
- **Monsters** owns the `monsters/<id>.json` species catalog: appearance
  reference, exploration behavior and a reserved monster-only artifact list.
  Artifacts attach only to a monster on free AttachmentPoints; a later artifact
  contract may give each one its own model/socket binding, stats and behavior.
  No combat stats, HP/AP/MP or gambits are part of this slice. **Shapes**,
  **Blocks** and **Prefabs** keep voxel geometry and placement; they do not
  share mesh data with native models. Camps and Dungeons reference species IDs
  only and never embed visual data.

### Delivery and verification

The work is split across ERE-83 (portable model/clip contract and runtime),
ERE-62 (Modeling), ERE-66 (Animation), ERE-84 (native actor appearances),
ERE-82 (native bundled actor visuals and removal of the glTF pipeline) and
ERE-68 (Monsters). ERE-36 and ERE-37 are canceled. ERE-38 depends on ERE-82.
No dual runtime or backward-compatibility fixture is kept: before the old loader
and assets are deleted, the bundled Hero, NPC and monster are recreated as real
native assets in the Studio. Automated contract, playback, validation, packaging
and multiplayer regression tests plus real runtime captures are required.
