# Hero Squads & Exploration AI — v0.0.15 architecture proposal

**Status:** review draft, 2026-12-17; maintainer subsequently authorized direct implementation without a separate architecture review meeting; no merge authorization. [ERE-39](https://linear.app/erelia-studio/issue/ERE-39). Functional reference: [P15 draft](https://github.com/EreliaStudio/KnowledgeBase/blob/planning/erelia-v0.0.15-squads-exploration/Projects/Erelia/Features/P15-HeroSquadsAndExplorationAI.md). Typed GDScript, Godot 4.5.1. All thresholds below are initial test/configuration proposals, not measured guarantees or gameplay balance.

## 1. Audited baseline and gate

PR [#38](https://github.com/EreliaStudio/Erelia/pull/38) merged into `dev/v0.0.14-entities-characters` at `9e9f5fe317d142fc25c60c4514e2b363b05e6482` (13 commits ahead, 0 behind main `01d14a9a4a359f3382d8209efa9a2ab18f924695`); main has not integrated it. Final PR validation [50058338276](https://github.com/EreliaStudio/Erelia/actions/runs/50058338276) completed successfully. ERE-34/35 Done; ERE-33/36–38 still In Progress. Do not equate merge into Epic branch with complete release: actual external Blockbench round-trip, installed Studio graphical usability, endurance and maintainer acceptance remain explicitly outstanding in PR 38. KB P14 update [PR #3](https://github.com/EreliaStudio/KnowledgeBase/pull/3) remains open, stacked on planning/erelia-godot-frontier; master lacks the current Erelia planning tree. Use pinned audited branch and approved direction, not obsolete archive sequence. Gate for release integration: maintainer accepts/integrates v0.0.14 and governing KB revisions. Direct development is explicitly authorized on a stacked v0.0.15 Epic branch; self-review, material scope changes and merge authorization are preserved. Proposed Epic branch `dev/v0.0.15-squads-exploration-ai` from integrated main; each approved Story branches from Epic, PRs target Epic. The documentation-only PR is based on v0.0.14 for accurate review; retarget/rebase after integration.

### Concrete inventory

| Existing files/symbols (at audited revision) | Reuse / required change |
|---|---|
| `applications/server/world/runtime_entity.gd` RuntimeEntity: id, definition, owner_account_id, world_id, facing, ready, motion; position derived from motion; static NPC/monster stored separately | Single authoritative transform and lifecycle retained. Move pose/discontinuity, last safe and controller-independent movement state to entity. Extend motion to active monsters; leave stationary NPCs cheap. |
| `entity_registry.gd` spawn rejects any second Hero owned by same account; registry global ID counter, in_world scans | Replace single-Hero guard by exactly three unique server-assigned slots per active squad. No account IDs in public state. Registry retains ownership, squad stores IDs, no new ECS. |
| `exploration_observer.gd` owns controlled reference, input epoch/queue, ready/spawn/last-safe/recovery/interest/portal flags; step both consumes input and moves Hero | Separate session manual input from entity motion and recovery; switch controlled ID without calling reset (reset currently reattaches and overwrites position). Keep existing sequence and rate limits; do not step an entity twice. |
| `exploration_stream.gd` simulate iterates observers (60 Hz); service streams at 20 Hz and publishes at max 30 Hz, 250 ms heartbeat; _publish_players includes only observer-controlled Heroes and stationary entities, excludes same session | Unified ready-entity step and spatial buckets; private roster; exclude only current controlled ID, not entire owner. Separate simulation terrain interests from client sent/wanted. Preserve caps/backpressure and incremental scheduling. |
| `chunk_store.gd` raw bytes, dirty revision, worker tasks, neighbor-aware geometry, overlay replace_city/refresh, region_known, is_ready; World3D per World | Add immutable geometry snapshot + revision token and localized navigation invalidation including neighbors/clearance halo. Collision readiness remains authority. Worker pure data; no scene/physics access. Retire jobs before world teardown. |
| `shared/voxel/shape.gd`, `collision_geometry.gd`, `chunk.gd` | Collision aliases, 8 orientations, 16³ encoded voxel bytes, actual oriented geometry; use common shape transform/template extraction, not separate terrain height generator or visual polygons. No current CardinalHeightSet implementation in audited GDScript shape schema. Road/terrain/dungeon layout helpers are geometry planners, not actor navigation. |
| `shared/character_geometry.gd`, `character_motion.gd` | Radius .26 m, height 1.8 m, max step 1 m, floor cos 50°, snap .27 m, speed 4 m/s, gravity 18, jump speed 6.5; existing PhysicsServer3D swept kinematic controller. Parameterize using bounded movement profile while preserving default behavior and motion tests; profile independence from visual scale. Current body on layer 0/mask 1 does NOT collide with actors; soft avoidance is explicit, not assumed physics. |
| `WorldRegistry.travel`, `server_state.gd` SQLite player_positions one row/account, async save/checkpoint, pending writes; `ExplorationStream._portal_entry/_relocate`, server._travel_portal | Single World membership/account, transactional travel, portal table and safe placement reused; extend DB travel/checkpoint to fixed three slots atomically. Current transfer moves one Hero and resets observer; preflight all placements and hold source pending until commit, including local transport. |
| `client/exploration_view.gd`, `movement_prediction.gd`, `remote_motion.gd`, CreatureView | One local predictor, remote buffers per ID (limit 16), camera/first-person local body hiding, GLB native semantic clips. Switch prediction role without world reset when same region; buffer full new control baseline, retain others as interpolated views. Do not duplicate rigs/assets; no new animation engine. |
| `server.gd`, RequestRouter, Session, `shared/protocol.gd`, MovementInput | Authenticated requests and scoped responses, 4096 inbound/16384 outbound bytes, movement bucket 80/s, other 20/s. Add bounded commands to existing validated route; test transport version negotiation; no arbitrary peer coordinates/IDs. |
| `tests/entity_lifecycle_checks.gd`, creature_test, physics_course_test, dungeon_motion_test, exploration_test, prediction_network_test, world_network_test, performance_regression_test, run_performance.py | Extend real fixtures; replace the obsolete 'duplicate owned Hero rejected' invariant with rejection of duplicate slot/fourth Hero; do not simply remove it. Preserve all unrelated tests and their timeouts. |

Review also current P02/P08/P09/P10/P11/P14, GDD and decisions; older 20 Hz or P0 voxel-model statements are superseded by runtime/Blockbench revisions. The source review is static, not a local execution or correctness proof.

## 2. Functional-to-technical boundary

```mermaid
flowchart TD
 Session --> Observer[Manual input / epoch / client interest]
 Session --> Party[Party membership]
 Observer --> Squad[3 slot IDs / controlled slot / modes]
 Squad --> Registry[Entity registry]
 Registry --> Runtime[Runtime entities]
 Runtime --> Motion[Existing CharacterMotion]
 Flow[ExplorationStream: fixed tick / service] --> Registry
 Flow --> AI[Exploration decisions / route cursor]
 AI --> Nav[World navigation service]
 Nav --> Store[ChunkStore: immutable snapshots / readiness / revision]
 AI --> LOS[Godot physics LOS]
 Flow --> Snapshot[Existing compact replication]
 Snapshot --> View[Entity view / one predictor / camera]
 Flow --> World[WorldRegistry / SQLite]
```

All authority on owning simulation thread. Registry owns entity lifetimes; squads/parties use IDs not mutable entity copies. One movement consumer per actor each fixed step: manual, follower, monster, committed action or neutral (Stay/idle). Pose derived from displacement/grounded/vertical, not desired velocity. No second authoritative transform, AI scene tree, service-oriented ECS or custom render system. World identity includes an explicit region key in nav interfaces (currently World ID; future instances must supply isolated region identity, not merely geometric offset).

## 3. Native navigation assessment and design choice

| Option | Benefits | Reasons not sufficient alone |
|---|---|---|
| NavigationServer3D + NavigationMesh/NavigationRegion3D | native 3D polygon corridors, multi-level surfaces, background baking/query concurrency, optional agent avoidance | Chunk seams need overlapping source geometry, aligned edges, rebake and map synchronization; 3D borders are x/z only; mesh agent clearance varies by profile; dynamic avoidance is not a guarantee of valid geometry; polygon surface IDs do not naturally supply stable 1m tactical nodes. Recast output must be verified against actual voxel collision. |
| AStar3D | native point graph, directed connections, weighted path | Still need extract surfaces, seam dependencies, hierarchical streaming, bounded work. One instance cannot be queried concurrently; no interruptible expansion budget exposed. AStarGrid2D loses stacked levels. |
| Custom incremental voxel graph + native physics | exact 3D surface identities and directed edges, future tactical extraction, explicit revision/unknown state and per-request budget | nontrivial geometry, clearance and memory work; incorrect graph could disagree with native collision. Must prove with fixtures, not assume superiority. |

Recommend **voxel-derived graph with native physics/controller, optionally native AStar3D for small isolated local immutable graphs where benchmark justifies**. Build a time-boxed comparison on same raw chunk snapshot, profiles and fixture: native NavigationServer3D region bake (procedural geometry arrays, not SceneTree), native AStar3D graph and bounded custom search. Measure correctness, multi-storey/seam, invalidation latency, memory per chunk, path p95/unreachable latency, thread contention, number of nodes/portals; adopt native path facilities if they meet stable surface/stream/budget requirements without duplicate graph. The voxel surface representation itself remains necessary for GDD combat-cell reuse. Do not use global navmesh per map, one graph per hero, unbounded AStar query per tick, or NavigationAgent target reset every tick. If hierarchical coarse graph adds more cost than flat bounded search in reference radius, defer coarse optimization behind same service contract.

Godot 4.5 docs: [Using navigation meshes](https://docs.godotengine.org/en/4.5/tutorials/navigation/navigation_using_navigationmeshes.html) (source geometry parsing and threaded baking, navigation chunks), [NavigationRegion3D](https://docs.godotengine.org/en/4.5/classes/class_navigationregion3d.html), [ProjectSettings](https://docs.godotengine.org/en/4.5/classes/class_projectsettings.html) (async sync/query threads), [Thread-safe APIs](https://docs.godotengine.org/en/4.5/tutorials/performance/thread_safe_apis.html), [PhysicsDirectSpaceState3D](https://docs.godotengine.org/en/4.5/classes/class_physicsdirectspacestate3d.html). Native navigation server queries have concurrency controls; shared AStar3D object is not thread-safe. This is a documentation assessment, no benchmark yet.

### Surface and graph contract

- Source: final coded cells after generation, prefabs, overlay, collision aliases and orientation; use collision geometry data/templates. For each voxel with upward walkable faces evaluate center and four cardinal crossing profiles (heights and intervals, not only one scalar; stair intermediate risers, inverted slabs). Node identity = region + full cell XYZ + stable within-cell surface ordinal. Store feet point/height and clearance; never conflate below/above bridge. Dense voxel volume is not resident nav data. Use compact packed arrays, deterministic local indices, bit flags, directed adjacency; skip entirely empty/unwalkable tiles. Derive profile-specific clearance or mask from shared structural surface data; cap number of validated profiles; current defaults support all prototype Heroes/monsters but tests include smaller/larger profiles.
- Verify foot support, normal/step thresholds using same physical profile, neighbor clearance for entire capsule, ceiling over crossings, endpoints and swept path, no diagonal corner cutting (initial cardinal links; optional smoothing only with swept check). Use offline data-only conservative geometry checks then native main-thread sampled/candidate motion queries as oracle; reject uncertain shape or unsupported geometry rather than create phantom link. Real movement execution always obeys current collision, so graph cannot authorize clipping; provide diagnostics for false negatives/positives. Do not use visual opacity to decide LOS or traversal. Collision shape aliases and all eight orientations tested.
- Up/down stairs and ramps connect if direction-specific physical step/drop allows. Walking descent threshold tied to tested controller behavior (not arbitrary cliff drops); explicit authored shaft connections stored separately as directed traversal kind with proven clear vertical corridor and landing. No edge back up just because same XZ, no portal as walk edge, no unbounded fall treated as a valid path. Jump is a separate action; free-jump remains manual per explicit exception. Climb later.
- Tile = 16³ chunk core with neighboring snapshot halo sized from configured maximum capsule, step height, crossing checks (include diagonals/vertical). Boundary connection key references both tiles and compatible node/edge + profile, validated only once both ready. Tile-local flood/strongly connected components for coarse graph, connectors on chunk boundaries (components, not entire chunks, to prevent false floor connection); directed inter-component arcs. A* coarse route over reachable loaded components then bounded fine search on corridor; refine local portion, deterministic tie break/cost using admissible distance; preserve valid alternatives if coarse approximation fails. Expose result status READY, PARTIAL/WAITING, UNREACHABLE_KNOWN, CANCELLED, INVALID; unknown cannot become unreachable unless entire permitted search region known. No guarantee of optimal path over unloaded whole World. Path requests publish short validated prefix and optionally extend; no speculative waypoint without support.
- Nav cache key: region identity, content/shape/profile schema hash, chunk coordinate, local geometry generation revision and neighbor dependency vector. Use monotonic revision per lifetime or generation token, not just coordinate or dirty bit; avoid ABA unload/reload. Cache immutable tile and route revision sets; on change remove all affected dependency halos including unchanged neighboring edges, cancel obsolete requests before next movement. Cache reuse on exact fingerprint or regenerate; LRU within byte/tile cap, never evict borrowed tile while worker active; deferred disposal of completed/stale work, cap in-flight bytes; no disk cache required at this stage.
- ChunkStore publishes a stable snapshot/readiness event on owning thread. Change detection must cover load, unload, collision republish and overlay changes (not only replace_city changed set). Worker receives copies/read-only bytes and geometry templates plus token, no SceneTree, mutable city store, RID or actor state. Results accepted only if all tokens + region lifetime + request owner generation still current. Navigation work lower priority than collision and join. Pause at known boundary; request ahead within ring/corridor quota, release on cancel/leave; never path through unknown. Avoid deadlock if graph requests chunks that are not in observer interest: include separate AI/hero retain/request queue into shared world union and fair generation cursor.

## 4. Proposed typed contracts (interfaces, not committed runtime code)

Names/paths are proposals. Existing classes are modified, not cloned. Self-review each group before implementation and record deviations; maintainer waived the separate architecture review meeting. Use typed RefCounted records where helpful; private algorithm details are flexible.

```gdscript
# shared/movement_profile.gd (immutable validated values by contract)
var id: String
var radius: float
var height: float
var step_height: float
var walk_drop: float
var floor_normal: float
var speed: float
var gravity: float
var jump_speed: float
func validate() -> String
# CharacterMotion: configure(profile) before attach; default exactly old constants
func configure(profile: MovementProfile) -> void
func step(direction: Vector2, jumping: bool, delta: float) -> void
func place(at: Vector3) -> bool
# add an action execution step driven by validated trajectory, not set_position
```

`RuntimeEntity`: add `slot: int` (-1 non-Hero), `motion_profile: MovementProfile`, `last_safe: Variant` (Vector3 or null), `motion_generation: int` (discontinuity, distinct from input epoch), `locomotion_speed: float`, `recover_after_edit: bool`. Preserve ID, definition, world/region, owner, motion and calculated position. Active monster uses same motion, stationary entity retains no body. No extra physics body for AI or local render. Registry `spawn(definition, world_id, position, owner_account_id="", store=null, slot=-1) -> RuntimeEntity` validates slot ownership, capacity and profile; `get_entity(id: String) -> RuntimeEntity`, `remove(id: String) -> void`, `in_world(world_id: String) -> Array[RuntimeEntity]` retained. Internally owner→bounded slot IDs, monotonic ID counter; ensure rollback if third creation fails. Registry cannot trust clients to select slots. Validate twice at controller bind. One simulation step per ready active entity/tick, neutral gravity for Stay, no stale command following switch/portal.

```gdscript
# applications/server/world/hero_squad.gd
var account_id: String
var hero_ids: Array[String] # exactly 3 once published; server assigned
var controlled_slot: int
var modes: Array[int] # FOLLOW / STAY preference, exactly 3
var stay_anchors: Array[Vector3]
var revision: int
var transfer_pending: bool
func controlled_id() -> String
func contains(entity_id: String) -> bool
func select(slot: int, expected_revision: int) -> String
func set_mode(slot: int, mode: int, anchor: Vector3) -> String
# ExplorationObserver retains manual inputs, client interest and epoch/acks;
# _squad is session-owned; bind does not change entity physics.
func bind_controlled(entity: RuntimeEntity) -> void
func reset_inputs() -> void
func consume_intent() -> Dictionary
# ExplorationStream is the only service mutating these with validated session.
func switch_hero(session: RefCounted, slot: int, revision: int) -> String
func companion_command(session: RefCounted, slot: int, mode: int, revision: int) -> String
```

One owner binding plus matching session/opened and registry object check; publish squad only after safe three-way spawn completed. Switch is a control discontinuity not a physical one: input epoch resets, pending commands retired, first authoritative prediction snapshot gives exact position/vertical/grounded new actor; old hero's motion continues as AI/neutral. Moving Hero's pending jump is not transferable; no resetting facing/physics at switch. Reject legacy unsequenced input after squad protocol negotiation, require authenticated sequenced stream and stale epoch rejection even after switch. Hand off local view by ID: remove new local from remote cache, previous local becomes interpolated at its authoritative motion sample, retain one CreatureView each. Separate per-entity motion generation on teleport/recovery from session-only epoch to avoid snapping unrelated remote views during switch. If client terrain not ready, show loading and neutral input, resume after collision-ready new view. Private three slot status (controlled/follow/stay/blocked/loading/traversing) no public account ID or hidden remote position. Owner may see roster independent of visibility.

### State persistence, travel and streaming

Reuse WorldRegistry/ServerState SQLite and worker queue; proposed schema `squad_slots(account_id, slot CHECK 0..2, world_id, x,y,z,facing,mode, PRIMARY KEY(account_id,slot))` plus `squad_state(account_id PK, controlled_slot, revision)`. Foreign keys and bound parameters; revision/generation stops late worker overwriting newer travel; preserve old location migration, transactional exactly three rows on new writes. Checkpoint only validated grounded positions, one coalesced latest snapshot/account, bounded jobs, do not persist input queue/AI path/runtime IDs. Use one transaction for membership + 3 positions + active slot. Restore malformed/missing slot via bounded placement or controlled failure, never silently delete other progress. Current player_positions compatibility migrate atomically or retained as legacy read-only after version bump; no competing writer. Proposed APIs `WorldRegistry.checkpoint_squad(account_id: String, region: String, snapshot: Dictionary) -> void`, `travel_squad(account_id: String, destination: String, placements: Array[Vector3], local: bool, expected_revision: int) -> String` async; store methods restore/save/queue follow existing async pattern. Account service remains unchanged.

Transfer coordinator in ExplorationStream: validate portal entry by manual actor only/authorization/lock/adjacent, prepare target store, pin bounded arrival chunk halos, bounded distinct landing capsule placement outside trigger and actor reservations; freeze command acceptance while pending; snapshot source revision/lifetime, validate after await. On precommit error release reservation and preserve source state/epoch reset if necessary; after persisted commit atomically publish all three same region/positions or if disconnected restore committed squad next join. Persisted state and world membership must not diverge; no durable commit followed by a runtime partial transfer. Hold arrival terrain revision/reservation until commit/publication or retry, serialize concurrent overlay change and transfer preflight; validate on same-World dungeon/airport as well. If a truly exceptional post-commit conflict occurs, suspend squad ready state, safely revalidate arrival within destination (no visible split) and report; test this explicitly. Stop companion/monster route requests for transferred entities, reset old client visibility, preserve ID, update physical motion generation. Reuse trigger suppression requiring actual new entry; other party members remain. Void recall exception per decision record; separate genuine fall from unknown data or legal shaft. Do not allow geometry edits to permanently strand a ready actor inside solid.

Simulation and client interests differ: owner sends only controlled Hero radius (existing 2,1,2), optionally bounded prefetch after switch; each owned hero retains own support/clearance + short nav corridor (Stay minimal halo), not 3 full streaming disks. Other active agents request bounded support/route frontier only while relevant; far actors pause safely rather than walking absent collision. Shared union merges all retainers with priority manual support > actor safety > client delivery > navigation lookahead. Generate fair across worlds, sessions and nav requests, cap world resident chunks and per-actor corridor tickets; cannot evict immediate support of active heroes; if cap reached stop expanding and show waiting; switching to a separated Hero re-prioritizes. Never leak server-only chunks to observers. Record owner private status without adding hidden enemy information. Far Stay remains logically present, supported and can be detected by relevant monsters/other players; no despawn solely due to camera.

```gdscript
# applications/server/world/navigation/navigation_service.gd
func attach_region(region_id: String, store: ChunkStore) -> void
func invalidate(region_id: String, coordinate: Vector3i, revision: int) -> void
func request_path(region_id: String, profile_id: String,
    from: Vector3, to: Vector3, entity_id: String, generation: int) -> int
func poll(request_id: int) -> PathResult # nullable while queued
func cancel(request_id: int) -> void
func service(deadline_usec: int) -> void
func detach_region(region_id: String) -> void
func stats() -> Dictionary
func close() -> void
# PathResult: status, request_id, region_id, profile_id, generation,
# surface_keys: Array[SurfaceKey], points: PackedVector3Array,
# tile_tokens: Dictionary, frontier and reason; immutable on publish.
# Shared SurfaceKey: region, cell: Vector3i, surface_ordinal: int.
```

Private records: TileSnapshot(core+halo immutable bytes and tokens), compact NavTile (packed spans, edges, components and seam connectors), queue/request ownership (entity ID + generation + target + cancellation), LRU byte accounting. Nav service must accept bounded admission and return explicit backpressure; owner cannot create arbitrary worker jobs from request. Keep profile catalog immutable; geometry comparison spike chooses exact representation. Geometry workers never access PhysicsServer3D state. On shutdown cancel, drain bounded worker jobs and release before destroying stores.

```gdscript
# applications/server/world/exploration_ai.gd
func set_follow(entity_id: String, leader_id: String, slot: int) -> void
func set_stay(entity_id: String, at: Vector3) -> void
func set_monster(entity_id: String, home: Vector3, patrol: PackedVector3Array) -> void
func forget(entity_id: String) -> void
func update_decisions(tick: int, deadline_usec: int) -> void
func intent(entity_id: String) -> Vector2
func stats() -> Dictionary
# per active entity: behavior state enum, goal/last_seen, request ID,
# path/cursor, path tokens, last_progress tick/position, retry tick,
# formation slot, target ID, home/patrol index, decision generation.
```

Formation desired offset in leader facing, stable member order; project nearby candidates to same reachable surface component (not nearest Y blindly). Wedge to single file when clearance or paths disagree; stable reassignment and reservation; soft separation using local spatial buckets, speed cap and deterministic priority/yield with no full RVO requirement. Followers may overlap transiently under congestion with current non-solid actor bodies; no false hard-block guarantee. Stop/arrive hysteresis; advance path cursor on swept reachable waypoint, never snap to node. Repath when goal displacement ~1–2m, stale token, significant off-path/progress timeout, with cooldown (e.g. 0.3–1s), exponential bounded retry and invalidation event; no re-query just because a tick elapsed. React to Stay/switch instantly. Stuck: detect actual displacement under intent, try alternate local corridor/offset then route; after finite failures stop, report; user can switch. Use shared spatial buckets at decision cadence for avoidance/detection (not all-to-all scan), measure before introducing a persistent complex index.

Monster finite-state machine: Idle→Patrol if authored reachable target; eligible vision→Alerted→Chase; lost (distance/LOS hysteresis)→SearchLastSeen→ReturnHome→Idle/Patrol; invalid target leave/transfer immediately invalidates. Active near any hero, lower decision rate for idle/far; physics stays fixed while moving/airborne. Use eye point and candidate eye/torso sample with PhysicsDirectSpaceState3D.intersect_ray on owning physics thread, collision mask terrain, loaded volume along ray (chunk traversal before query), no self hit. FOV/LOS threshold and hysteresis server config; target by distance and stable ID, do not switch each tick. No claim until future encounter. Chase stops at configurable engagement range, no damage/clock; expose neutral server event only if required by future consumer, no premature encounter class. Persistent monster population/hostile respawn not now.

### Targeted Jump (separate action)
```gdscript
# applications/server/world/exploration_actions.gd
func candidates(session: RefCounted, action: String, epoch: String) -> Dictionary
func commit(session: RefCounted, token: String, surface: Dictionary, epoch: String) -> String
func cancel(session: RefCounted, token: String) -> String
func update(entity: RuntimeEntity, delta: float) -> void
func clear(entity_id: String) -> void
```
Server issues bounded finite choices in a token scoped to entity/control epoch/region/terrain dependencies with short expiry and packet budget. Candidate generation from supported surfaces in physical range plus actual swept capsule trajectory, clearance and landing. Compute reachable trajectory from current profile/gravity, use real physics during execution; don't promise impossible speed/range or use visual animation root motion. Token only permits selection of returned candidate; revalidate actual state, reservation and geometry on commit. Client shows top-down candidate markers from server and allows cancel; manual movement neutral while selection; World continues. Preserve ordinary free-jump input and prediction separately; targeted action server-authoritative, predictor pauses/resets at action transition then reconciles, no false local teleport. Use distinct traversal executor for compatible directed shaft, preserve unbounded authored drop with loaded safe landing path but no upward connection. Followers evaluate short candidate list only after known walking failure/separation, choose minimum feasible reconnection cost using shared service with bounded search, invalid candidates stop. Climb not built; execution API can later support it. If targeting pending on switch/travel clear; committed traversal finish or guarded safe cancel on actual geometry invalidation/disconnect. No Encounter clock.

### Party and network contracts

```gdscript
# applications/server/party_registry.gd
func invite(inviter_account: String, target_handle: String) -> String
func respond(account: String, invite_id: String, accept: bool) -> String
func leave(account: String) -> String
func disconnect(account: String, now_ms: int) -> void
func reconnect(account: String, now_ms: int) -> void
func expire(now_ms: int) -> void
func view(account: String) -> Dictionary
```
Party IDs + member account IDs private, public opaque online handles and display labels (duplicate names valid), leader/expiration/revision, per-account membership index, bounded invitations. Authenticated recipient only, same server, max four, unique membership, transient grace proposed 60s then leave; leader transfer stable order; no privilege over heroes, no global party teleport. Invite/accept/leave UI; party metadata only to members/invite recipients. Party roster owner-private vs world entity visibility; avoid revealing remote positions. Store party in memory, no account DB coupling. Clean up after grace/shutdown.

Proposed protocol version or explicit exploration capability handshake before enabling squads (old clients rejected clearly; review package compatibility). Existing RPC router accepts actor only through authenticated session: `squad.select {slot, revision}`, `squad.mode {slot, mode, revision}`, `exploration.action_candidates {action, epoch}`, `exploration.action_commit {token,surface,epoch}`, `exploration.action_cancel {token}`, `party.invite {handle}`, `party.respond {invite_id,accept}`, `party.leave {}`. Strict keys/types/bounds; caps and nonce/revisions, no arbitrary entity ID/position. `squad.changed` private snapshot: slots, IDs, modes/status, active slot, revision, current control baseline (epoch, tick, ack, at, vertical, grounded, ready); `party.changed` private revision/member list. `exploration.players` retains compact records for every visible distinct ready entity except controlled ID; renamed only if versioned. Remote motion generation independent of control epochs; transfer clears world state and same-world relocate uses reset generation. Fragment all large snapshots by actual byte cap and part-set baseline/world/control revision/tick, reject stale/incomplete, atomic replace only complete, bounded assembler (one latest set + timeout), calculate per-publication total byte/fragment budget before enqueuing, skip whole snapshot when backpressured, recompute next time, heartbeat recovery. Current _send ignores enqueue result for visibility bookkeeping: verify send success and never advertise unsent baseline; close/resync on partial enqueue failure if required. Keep control/reset messages priority; owner prediction envelope lossless. Profile full snapshot cost for 30+ moving entities, introduce compact delta only if measured need with resync/late join tests, no parallel redundant stream. No high-rate AI path network traffic.

## 5. Scheduling, profiling and acceptance

60 Hz = 16.67 ms tick; continue native fixed physics callback. No new simulation loop. Main tick: sync lifetimes; process validated queued control/action transitions; update fair decision batches and apply completed valid route intents only within budget; step each active ready body once; handle recovery/portals; collect actual poses. Existing process service: generation, collisions, nav result publication, visibility and checkpoint on wall-clock cadences. Bounded worker pool low priority/number, avoid contention with 4 existing chunk tasks and expensive 2 layout workers. Stagger active decisions (initial follower 10 Hz, pursuing monster 5–10 Hz; idle near 2 Hz; irrelevant far 0.5–1 Hz or suspended); no dynamic reduction for airborne/manual physics or active threats. Schedule overdue work round-robin, not catch-up bursts. Budget proposals below tune via matched benchmark, not unconditional acceptance numbers.

| Metric / limit | Initial design proposal |
|---|---|
| AI decision + LOS + route publish main-thread | soft 1.5 ms/tick, reserve 0.5 ms for result/dispatch; count and time budget, explicit missed/retry counters |
| Path/build worker | global at most 2 nav jobs (start 1), low priority; max 1 outstanding request/entity, coalesce newer goal; capped 256 pending (admission failure/status), time/expansion slices e.g. 2,000 expanded nodes/job then resume/cancel; no unbounded native call |
| Nav memory | shared packed tile budget initially 64 MiB/region, global 128 MiB incl in-flight/results/paths (measure and adjust), bounded active pins, LRU; budget failure -> Waiting, never remove required support |
| Repath | 0.3s minimum cooldown in normal chase/follow, threshold displacement 1–2m, bounded retry backoff up to 2s; invalidation stops unsafe step immediately |
| Network | preserve session request/token limits, max packet 16KiB, up to 30Hz moving snapshots/250ms unchanged heartbeat, explicit per-peer buffer/byte caps; compare aggregate B/s and p95 per-client; no unbounded deferred message queue |
| Server qualification | all-ready windows target ~60 Hz (proposed minimum 59.5Hz), physics work p99 ≤10ms target, no sustained >16.67ms or catch-up/starvation; report p50/p95/p99/max, overruns/gaps and time in each phase, not just mean. Shared CI timings report-only unless deterministic failure; hardware gate on agreed machine. |

Telemetry opt-in, extend current RuntimeMetrics and run_performance.py. Track physics steps per actor (assert ≤1), AI update rates/oldest wait, path jobs/rejected/coalesced/cancelled/stale, p50/95/99 search latency & nodes, nav build/cache hit/bytes and residency/eviction/revisions, LOS count/cost, stuck duration/resolved/failure, chunk pending/dirty, server RSS/CPU, client RSS/frame times/GPU when graphical, outbound application bytes (separate from transport), prediction divergence/input queue/corrections, interpolation/snapshot drops. Measure p95 first path, partial-result wait, control-switch ack and portal transfer readiness. Disclose latency/CPU/RAM setup, seed, SHA, warmup, sample duration and actor counts. Guard zero script errors, leaks, stale control/route, no terrain clips/false-positive unsupported path and queue caps irrespective of machine.

### Reproducible matrix (future work, not run)

| Suite | Scenarios |
|---|---|
| Unit | shape extraction for cube/slab/ramp/stairs/rotations/inversion/collider alias; clearance across edge/ceiling; stacked distinct surface keys; directed shaft, no jump edges; invalid profile/IDs; coarse components vs exhaustive bounded reference on seeded small graph; deterministic ties, unknown vs no route; path cancellation/ABA; registry 3 slots, 4th reject, ownership; input epochs; FOV boundary/ties, LOS occlusion, target loss timers, invitation expiry, migration. |
| Native physics integration | existing physics course expanded with ramp/stair/bridge deck and lower route, overhead and wall; all graph endpoints/edges verified by actual movement fixture incl both directions; two profiles (fit vs not), narrow/blocked corridors, supported shaft descent vs void, city overlay invalidation race during route, chunk loading/unloading across X/Y/Z; freeze at unknown, safe retry. |
| Real server/client | 1 + observer, 2 and 4 party clients; 3/6/12 identities; control switch airborne/stay/far, overlapping request epochs, unauthorized slot/invite, party fifth and simultaneous accept; follow/wedge/single-file/stay/stuck and resume, free + targeted jump and cancel while monster moves; vision leader/follower/Stay and other party, wall/behind/vertical floor, pursuit then loss/return; same-world dungeon/airport and locked/back/forward portals, distinct safe arrival, rollback on storage or geometry failure, disconnect mid-transfer and reconnect/restart; late join, chunk visibility exit/re-entry, fragmented snapshot 30+ entities, congestion/RTT jitter, no hidden info or stale views. |
| Matched flat | v0.0.14 vs v0.0.15: 1/4/10 players, 3/12/30 Heroes on new, 0 then 12 and 30/60 configurable monsters, idle and moving, clustered and dispersed; same machine, Godot 4.5.1, seed, duration, stream radius and network, compare baseline incl per-actor normalization. |
| Generated | fixed Wild Coast-like representative seed, actual city/stairs/bridges/dungeon, 4 and 10 clients, 30–60 monsters; simultaneous portal, overlay update, cliff/blocked routes, chunk churn; stress unreachable targets, cap active monsters and report graceful waiting. No full graph for 300×300 world; include broad generated-world streaming scenario. |
| Latency + endurance | nominal RTT 0/50/100ms, jitter 0/5/20ms, temporary stalls/drop/reconnect; 60s warmup then 120s load repeated 3 times (same seed) and opt-in 30min endurance, peak memory and post-disconnect retained counters, after retirement compare baseline and no monotonic growth; optional 20-player stress not supported capacity claim. |
| Regression | existing full validate/packaging workflows, account/auth/SQLite, prediction, collision/chunk revisions, portals and all world/city/road/dungeon/Studio/creature regressions; real exported Windows client (manual when available), Linux headless server, server package without art. Explicit timeout per wait/integration phase, fail with last diagnostics; never weaken existing test or assert CI green without exact revision. |

Previous [PR #38](https://github.com/EreliaStudio/Erelia/pull/38) short 10-client matched run (6s 50±5ms RTT, only two stationary fixtures): min 59.980Hz, work p99 3.878ms, server RSS 143,560 KiB, aggregate 519,952 B/s, all 10 converged. These are comparison context not evidence for nav or 30 Heroes. Existing performance workflows opt-in and numerical logs; standard CI no heavy captures/artifacts. Final acceptance on explicit request: actual Godot screenshots of 3-hero switch HUD, wedge and narrow formation, bridge above/below nav overlay, targeting cells, monster LOS occluded/unoccluded, 4 clients/12 Heroes, distinct portal landing; GIFs for switching, follow/stairs, blocked recovery, targeted and free jump, chase/loss and portal transfer. Include seed, SHA, real runtime capture manifest and timings; do not synthesize imagery.

## 6. Slices, risks and self-review

Ship playable increments with tests: owned squad + control, shared terrain surface extraction/prototype, streamed navigation, companion follow, squad travel/restore, targeted traversal, monster AI, parties/visibility, integrated benchmark. Parallelizable profiles/navigation and control after direct development authorization and independent branch review; follow needs both; explicit action needs nav + follow; party can follow squad lifecycle independently, final gate depends on all. Keep feature tests in each Story; integration ticket not a substitute. Each Story PR into Epic, no merges without authorization; stack the functional branch on the audited v0.0.14 revision until integrated prerequisites.

Architecture review findings addressed in this draft:
- Most serious issue is observer-owned motion/interest; naive extra controllers would double-step or unload Stay support. Entity owns motion/recovery; separate interest union and manual authority. Public snapshot filters only controlled ID.
- Distinct control epoch vs physical discontinuity; reject old inputs even when switch in same world and avoid stale partial snapshots. Keep one local prediction and share rendering.
- Naive heightmap or per-chunk connected flag conflates floors; stable 3D key, directional components and certified clearance plus physics oracle. No jump edge; separate downward shaft and targeted action. Native nav spike is a gate, not a claim custom is faster.
- Existing storage single account coordinate cannot preserve three positions. Transactional fixed-slot checkpoint, bounded queue and write generation, all-or-none destination preflight, runtime atomic publication. Existing provisional site completion remains outside new gameplay.
- Body mask excludes actor collision; do not claim hard collision. Soft separation/goal occupancy and deterministic yielding first. Consider solid actor collision only after explicit decision and prediction consequences measured.
- Avoid visibility-driven despawn (Stay can be detected) and remote coordinate leakage; separate simulator data from client interest. Cap nav requests/memory/worker concurrency; unknown never pathable.
- No roster editor, ECS, full global graph, broad world generator rewrite, combat state/clocks, inventory, procedural camp spawn or dungeon instances. Preserve .16 and .18 extension boundaries.
- Remaining decisions: verify checkpoint/migration and transfer reservation approach against storage/overlay races; confirm switch while committed action, party grace, soft vs hard actor collision, exact fall/shaft and Jump rules, patrol tuning and chosen test hardware. Benchmark native vs custom before committing implementation details. These are proposed defaults to measure and review, not results. At initial architecture preparation no v0.0.15 code or tests were run.


## Implementation handoff

Maintainer authorization recorded in ERE-39. ERE-49–57 created. Epic branch `dev/v0.0.15-squads-exploration-ai` stacked on v0.0.14, story `dev/ere-49-hero-squad-control`. Initial [PR #40](https://github.com/EreliaStudio/Erelia/pull/40) covers registry ownership and handoff primitives, focused Godot 4.5.1 tests passing; actual squad entry/UI/replication remains. No release integration or merge authorized.
