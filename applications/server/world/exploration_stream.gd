extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Protocol = preload("res://shared/protocol.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const EntityRegistry = preload("res://applications/server/world/entity_registry.gd")
const Follower = preload("res://applications/server/world/follower_controller.gd")
var _followers: Dictionary = {}
const Monster = preload("res://applications/server/world/monster_controller.gd")
const Behavior = preload("res://shared/entities/monster_behavior.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")
const Fixtures = preload("res://shared/entities/fixture_catalog.gd")
var _fixture_catalog := Fixtures.defaults()
var _monster_profile := Profile.new()
var _monsters: Dictionary = {}
var _monster_config: Dictionary = {}
var _monster_step_max_ms := 0.0
var _actors_by_world: Dictionary = {}
var _heroes_by_world: Dictionary = {}
const HeroSquad = preload("res://applications/server/world/hero_squad.gd")
const RuntimeEntity = preload("res://applications/server/world/runtime_entity.gd")
const EntityDefinition = preload("res://shared/entities/entity_definition.gd")
const CityOverlay = preload("res://applications/server/world/city_overlay.gd")
const CityDefinition = preload("res://applications/server/world/city_definition.gd")
const CityState = preload("res://applications/server/world/city_state.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const Streets = preload("res://applications/server/world/city_streets.gd")
const PortalTable = preload("res://shared/voxel/portal_table.gd")
const MAX_IN_FLIGHT := 4
const Movement = preload("res://shared/movement_input.gd")
const TICK := Movement.TICK
const STREAM_INTERVAL := 1.0 / 20.0
const SNAPSHOT_INTERVAL := 1.0 / 30.0
const SNAPSHOT_HEARTBEAT_MS := 250
const MAX_LAYOUT_TASKS := 2
const CHUNK_BULK_BUFFER_BYTES := 24000
const MAX_CHUNKS_PER_PASS := 12
const MAX_CHUNKS_PER_PEER := 3
const MAX_UNLOADS_PER_PASS := 24
const MAX_UNLOADS_PER_PEER := 6
const STREAM_BUDGET_USEC := 3500
const IDLE_USEC := 60000000

var _root := ""
var _catalog: Dictionary = {}
var _geometry := Geometry.new()
var _radius := Observer.RADIUS
var _stores: Dictionary = {}
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
var navigation := Navigation.new()
var _nav_interest_revision := -1
var _nav_generation_cursor := 0
var _layout_tasks: Dictionary = {}
var _layout_errors: Dictionary = {}
var _closing := false
var _preparing := 0
var _retire_task := -1
var _idle_since := {}
var _observers: Dictionary = {}
# Until the atomic travel/restore and companion stories are integrated, the
# development-only squad scenario is opt-in. The ordinary release path is
# intentionally untouched by this intermediate implementation.
var _squad_enabled := OS.get_environment("ERELIA_ENABLE_SQUADS") == "1"
var _squads: Dictionary = {}
var _squad_pending: Dictionary = {}
var _support_interests: Dictionary = {}
var _entities := EntityRegistry.new()
var _fixture_retry: Dictionary = {}
var _hero_definition := EntityDefinition.new("hero", EntityDefinition.HERO, "hero", "Hero")
var _world_interests: Dictionary = {}
var _interest_dirty := true
var _stream_due := 0
var _snapshot_due := 0
var _checkpoint_due := 0
var _generation_cursor := 0
var _send_cursor := 0
var _world_cursor := 0
var _spawn_cursor := 0
var _entry_waiters: Array[RefCounted] = []
var _last_entry_frame := -1
var _reset_max_ms := 0.0
var _peak_input_queue := 0
var _peak_outbound_bytes := 0
var _chunk_backpressure := 0
var _sent_chunks := 0
var _peak_generation_pending := 0
var _peak_layout_pending := 0
var _layout_max_ms := 0.0
var _service_max_ms := 0.0
var _spawn_step_max_ms := 0.0
var _motion_step_max_ms := 0.0
var _sync_max_ms := 0.0
var _metrics_enabled := OS.get_environment("ERELIA_PERF_METRICS") == "1"
var _simulation_tick := 0
var _city_content: Dictionary = {}


func configure(root: String) -> String:
	_root = root
	_fixture_catalog = Fixtures.load_config(root)
	if _fixture_catalog.has("error"):
		return str(_fixture_catalog.error)
	_hero_definition = Fixtures.definition(_fixture_catalog, "hero")
	_monster_profile = Fixtures.profile(_fixture_catalog)
	_monster_config = Behavior.load_config(root, _fixture_catalog.monster_behavior)
	if _monster_config.has("error"):
		return str(_monster_config.error)
	_catalog = Chunk.catalog(root)
	if _catalog.has("error"):
		return str(_catalog["error"])
	var horizontal := OS.get_environment("ERELIA_STREAM_RADIUS_XZ")
	var vertical := OS.get_environment("ERELIA_STREAM_RADIUS_Y")
	if not horizontal.is_empty():
		if not horizontal.is_valid_int() or int(horizontal) < 1 or int(horizontal) > 4:
			return "ERELIA_STREAM_RADIUS_XZ must be 1–4."
		_radius.x = int(horizontal)
		_radius.z = int(horizontal)
	if not vertical.is_empty():
		if not vertical.is_valid_int() or int(vertical) < 1 or int(vertical) > 2:
			return "ERELIA_STREAM_RADIUS_Y must be 1–2."
		_radius.y = int(vertical)
	return _geometry.configure(root, _catalog["references"])


# Capture the state on the main thread. The worker only reads its private
# snapshot and constructs terrain and overlay metadata, never physics RIDs.
func _layout_input(world: RefCounted) -> Dictionary:
	return {
		"id": world.definition.id,
		"config": world.definition.generation.duplicate(true),
		"seed": world.definition.seed,
		"city": bool(world.definition.features.get("city", false)),
		"previous": world.previous_id,
		"following": world.following_id,
		"state": CityState.snapshot(world.city_state),
		"events": world.completed.duplicate(),
		"open": world.exit_open,
	}


func _build_layout(snapshot: Dictionary) -> Dictionary:
	var terrain := Terrain.new()
	var error := terrain.configure(_root, snapshot["config"], snapshot["seed"], _catalog)
	if not error.is_empty():
		return {"error": error}
	var content: Dictionary = {}
	var overlay: CityOverlay
	var portal_anchor: Dictionary = {}
	if snapshot["city"]:
		content = CityDefinition.for_world(_root, snapshot["config"])
		if content.has("error"):
			return content
		if not CityState.compatible(snapshot["state"], content["data"]):
			return {"error": "Saved city does not match the configured catalog."}
		if not snapshot["previous"].is_empty() or not snapshot["following"].is_empty():
			portal_anchor = CityOverlay.new().initial_portal_anchor(terrain, content)
			if portal_anchor.has("error"):
				return portal_anchor
	error = terrain.assemble(_root, snapshot["config"], snapshot["previous"], snapshot["following"], snapshot["city"], true, portal_anchor)
	for issue in terrain.exterior.issues:
		push_warning(issue)
	if not error.is_empty():
		return {"error": error}
	if snapshot["city"]:
		overlay = CityOverlay.new()
		overlay.compose(terrain, content, snapshot["state"], true, true)
	# Camp roads exist before the first construction or completion event.
	var has_camps := false
	for site: Dictionary in terrain.exterior.sites:
		if str(site["id"]).begins_with("camp-"):
			has_camps = true
			break
	if has_camps or snapshot["open"] or not snapshot["events"].is_empty() or (overlay != null and not overlay.parcels.is_empty()):
		if overlay == null:
			overlay = CityOverlay.new()
			overlay.spawn = terrain.spawn()
		Store.Roads.new().build(terrain, overlay, snapshot["events"], snapshot["open"])
	return {"terrain": terrain, "overlay": overlay, "content": content, "spawn": Store.prepare_spawn(terrain, overlay)}


func _publish_layout(snapshot: Dictionary, result: Dictionary) -> Dictionary:
	if result.has("error"):
		return result
	var id: String = snapshot["id"]
	if not _stores.has(id):
		var store := Store.new()
		store.geometry = _geometry
		store.terrain = result["terrain"]
		store.spawn_data = result["spawn"]
		if result["overlay"] != null:
			store.replace_city(result["overlay"], snapshot["state"], result["spawn"])
			store.completed = snapshot["events"].duplicate()
			store.exit_open = snapshot["open"]
		if snapshot["city"]:
			_city_content[id] = result["content"]
		_stores[id] = store
		navigation.attach_region(id, store)
	return {"store": _stores[id]}


# Direct metadata callers use the same builder synchronously. The live
# server prepares the current World and its reciprocal targets first.
func _store(world: RefCounted) -> Dictionary:
	var id: String = world.definition.id
	if _stores.has(id):
		return {"store": _stores[id]}
	var snapshot := _layout_input(world)
	return _publish_layout(snapshot, _build_layout(snapshot))


# Start the current layout and its reciprocal targets together. Each
# waiter still uses the shared per-world job and global two-worker limit.
func prepare(world: RefCounted, worlds: RefCounted, tree: SceneTree) -> String:
	_preparing += 1
	var targets: Array[RefCounted] = [world]
	for destination: String in [world.previous_id, world.following_id]:
		if not destination.is_empty():
			targets.append(worlds.world(destination))
	var results := {}
	for index in range(targets.size()):
		_prepare_target(targets[index], tree, results, index)
	while results.size() < targets.size() and not _closing:
		await tree.process_frame
	_preparing -= 1
	if _closing:
		return "Server is shutting down."
	for index in range(targets.size()):
		if not results[index].is_empty():
			return results[index]
	return ""


func _prepare_target(world: RefCounted, tree: SceneTree, results: Dictionary, index: int) -> void:
	results[index] = await _prepare_store(world, tree)


# Coalesce simultaneous requests for the same World. Polling a worker
# yields to the network loop, including authentication and pings.
func _prepare_store(world: RefCounted, tree: SceneTree) -> String:
	var id: String = world.definition.id
	while not _closing:
		if _stores.has(id):
			return ""
		if not _layout_tasks.has(id):
			if _layout_tasks.size() >= MAX_LAYOUT_TASKS:
				await tree.process_frame
				continue
			var snapshot := _layout_input(world)
			if _layout_errors.has(id) and _layout_errors[id]["snapshot"] == snapshot:
				return str(_layout_errors[id]["error"])
			var output: Array[Dictionary] = [{}]
			var task := WorkerThreadPool.add_task(func() -> void:
				output[0] = _build_layout(snapshot))
			_layout_tasks[id] = {"task": task, "snapshot": snapshot, "output": output, "started": Time.get_ticks_usec()}
			_peak_layout_pending = maxi(_peak_layout_pending, _layout_tasks.size())
		var pending: Dictionary = _layout_tasks[id]
		if not WorkerThreadPool.is_task_completed(pending["task"]):
			await tree.process_frame
			continue
		WorkerThreadPool.wait_for_task_completion(pending["task"])
		_layout_tasks.erase(id)
		_layout_max_ms = maxf(_layout_max_ms, float(Time.get_ticks_usec() - int(pending["started"])) / 1000.0)
		var snapshot := _layout_input(world)
		if pending["snapshot"] != snapshot:
			continue
		var result: Dictionary = pending["output"][0]
		if result.has("error"):
			_layout_errors[id] = {"snapshot": snapshot, "error": result["error"]}
			return str(result["error"])
		_publish_layout(snapshot, result)
		return ""
	return "Server is shutting down."


# Resolve the reciprocal destinations without recursively linking adjacent Worlds.
# Publish only the complete table, independent of streamed chunk lifetime.
func _connect_portals(world: RefCounted, worlds: RefCounted) -> String:
	if world.portals_linked:
		return ""
	var store: Store = _stores.get(world.definition.id)
	if store == null:
		return "Source World was not prepared."
	var table := PortalTable.new()
	for portal in store.terrain.portals:
		var destination_id: String = portal["destination"]
		var target: Store = _stores.get(destination_id)
		if target == null:
			return "Destination World was not prepared."
		var reciprocal: Dictionary = {}
		for candidate in target.terrain.portals:
			if candidate["destination"] == world.definition.id:
				reciprocal = candidate
				break
		if reciprocal.is_empty():
			return "Missing reciprocal portal."
		if table.register(portal["id"], portal["trigger_cells"], destination_id, reciprocal["arrival"]) != OK:
			return "Invalid portal table."
	for link in store.terrain.exterior.links:
		if table.register(link["id"], link["cells"], world.definition.id, link["arrival"]) != OK:
			return "Invalid local portal table."
	world.portal_table = table
	world.portals_linked = true
	return ""


func _portal_entry(session: RefCounted, observer: Observer, worlds: RefCounted, previous: Vector3, transfer: Callable, send: Callable) -> void:
	var world = worlds.world(observer.world_id)
	if not world.portals_linked:
		return
	# Feet are on a collision boundary. Test the interior of the Hero instead.
	var offset := Vector3.UP * 0.8
	var link: Dictionary = world.portal_table.entry(previous + offset, observer.position + offset)
	if link.is_empty():
		return
	if _squads.has(session):
		_send(send, session, "portal.failed", {"world_id": observer.world_id, "code": "squad_travel_not_available"})
		return
	if link["world_id"] == observer.world_id:
		var error := await _relocate(session, observer, worlds, send, link["position"])
		if not error.is_empty():
			_send(send, session, "portal.failed", {"world_id": observer.world_id, "code": error})
		return
	observer.portal_pending = true
	observer.reset_inputs()
	observer.direction = Vector2.ZERO
	observer.jump = false
	await transfer.call(session, link)
	observer.portal_pending = false


func matches_content(revision: String) -> bool:
	return not _catalog.has("error") and revision == _catalog.get("revision")


# At most one authenticated initial observer publication per rendered frame.
# World layout preparation can coalesce dozens of waiters; releasing them in
# one frame otherwise concentrates physics-body creation and reset payloads.
func await_entry_slot(session: RefCounted, tree: SceneTree) -> bool:
	_entry_waiters.append(session)
	while not _closing and session.socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
		var frame := Engine.get_process_frames()
		if _entry_waiters.front() == session and frame != _last_entry_frame:
			_entry_waiters.pop_front()
			_last_entry_frame = frame
			return true
		await tree.process_frame
	_entry_waiters.erase(session)
	return false


func enter(session: RefCounted, world: RefCounted, revision: String, send: Callable, saved: Variant = null, worlds: RefCounted = null, active_mask: int = 7) -> String:
	if _closing or not session.opened or session.account_id.is_empty():
		return "not_exploring"
	if not matches_content(revision):
		return "content_mismatch"
	if _observers.has(session):
		return "already_exploring"
	var result := _store(world)
	if result.has("error"):
		push_warning(str(result["error"]))
		return "invalid_terrain"
	if worlds != null:
		var error := _connect_portals(world, worlds)
		if not error.is_empty():
			push_warning(error)
			return "invalid_portal_layout"
	var store: Store = result["store"]
	var entity: RuntimeEntity
	if _squad_enabled:
		var positions: Array[Vector3] = [store.spawn(), store.spawn(), store.spawn()]
		var squad := _entities.reserve_squad(_hero_definition, world.definition.id, positions, session.account_id, store, active_mask)
		if squad == null:
			return "invalid_entity_spawn"
		_squads[session] = squad
		var remaining: Array[int] = []
		for slot in range(HeroSquad.SIZE):
			if squad.is_active(slot) and slot != squad.controlled_slot:
				remaining.append(slot)
		if not remaining.is_empty():
			_squad_pending[session] = {"remaining": remaining, "candidate": 0, "deadline": 0}
		entity = _entities.get_entity(squad.controlled_id())
	else:
		entity = _entities.spawn(_hero_definition, world.definition.id, store.spawn(), session.account_id, store)
	if entity == null:
		if _squads.has(session):
			_entities.release_squad(_squads[session])
			_squads.erase(session)
			_squad_pending.erase(session)
		return "invalid_entity_spawn"
	var observer := Observer.new(entity)
	_observers[session] = observer
	_reset(session, observer, store, world.definition.id, send, saved)
	return ""


func _reset(session: RefCounted, observer: Observer, store: Store, id: String, send: Callable, saved: Variant = null) -> void:
	var started := Time.get_ticks_usec() if _metrics_enabled else 0
	var spawn := store.spawn()
	var occupied := 0
	for other in _observers:
		if other != session and _observers[other].world_id == id:
			occupied += 1
	# Small deterministic offset so the initial demonstration does not
	# superimpose every capsule at exactly the same position.
	spawn.x = clampf(spawn.x + 2.0 * (occupied % 4), 0.5, store.terrain.dimensions.x - 0.5)
	spawn.z = clampf(spawn.z + 2.0 * int(occupied / 4), 0.5, store.terrain.dimensions.z - 0.5)
	if store.terrain.floating and not store.terrain.layout.spawn_reserved(floori(spawn.x), floori(spawn.z)):
		spawn = store.spawn()
	else:
		spawn.y = store.surface_at(floori(spawn.x), floori(spawn.z))
		if spawn.y <= 0:
			spawn = store.spawn()
	observer.reset(id, spawn, store, saved)
	_interest_dirty = true
	var reset := {"world_id": id, "entity_id": observer.controlled.id, "position": _position(observer.position),
		"epoch": observer.epoch, "tick": _simulation_tick, "size": Chunk.components(store.terrain.extent()), "radius": Chunk.components(_radius)}
	for link in store.terrain.exterior.links:
		if observer.position == link.arrival:
			reset["facing"] = _position(link.facing)
			break
	_send(send, session, "exploration.reset", reset)
	_publish_city(session, store, id, send)
	var placements: Array[Dictionary] = []
	for portal in store.terrain.portals:
		var center := Vector3.ZERO
		var count := 0
		var origin: Vector3i = portal["origin"]
		for cell: Vector3i in portal["trigger_cells"]:
			if cell.y == origin.y:
				center += Vector3(cell) + Vector3(0.5, 0, 0.5)
				count += 1
		if count > 0:
			placements.append({"id": portal["id"], "destination": portal["destination"],
				"arrival": _position(portal["arrival"]), "entry": _position(center / count)})
	_send(send, session, "exploration.portals", {"world_id": id, "portals": placements})
	if _metrics_enabled:
		_reset_max_ms = maxf(_reset_max_ms, float(Time.get_ticks_usec() - started) / 1000.0)


func input(session: RefCounted, params: Dictionary) -> String:
	if not _observers.has(session):
		return "not_exploring"
	if not Movement.valid(params):
		return "invalid_arguments"
	var observer: Observer = _observers[session]
	if not session.opened or observer.controlled.owner_account_id != session.account_id or _entities.get_entity(observer.controlled.id) != observer.controlled or _squad_pending.has(session):
		return "not_exploring"
	if params.has("sequence"):
		return observer.enqueue(params)
	if observer.sequenced:
		return "sequenced_movement_required"
	observer.input(Movement.direction(params), params["jump"])
	return ""


func select_hero(session: RefCounted, params: Dictionary) -> String:
	if params.size() != 2 or not Movement.integer(params.get("slot"), 0, HeroSquad.SIZE - 1) or not Movement.integer(params.get("revision"), 1, Movement.MAX_SEQUENCE):
		return "invalid_arguments"
	var squad: HeroSquad = _squads.get(session)
	var observer: Observer = _observers.get(session)
	if squad == null or observer == null or not session.opened or squad.account_id != session.account_id or _squad_pending.has(session):
		return "not_exploring"
	if int(params["revision"]) != squad.revision:
		return "stale_squad"
	if observer.controlled.id != squad.controlled_id() or _entities.get_entity(observer.controlled.id) != observer.controlled:
		return "invalid_control_target"
	var slot := int(params["slot"])
	var target := _entities.hero_at(session.account_id, slot)
	if target == null or target.id != squad.hero_id(slot) or not squad.is_active(slot):
		return "invalid_control_target"
	var error := observer.bind_controlled(target)
	if not error.is_empty():
		return error
	error = squad.select(slot, squad.revision)
	for index in range(HeroSquad.SIZE):
		var id := squad.hero_id(index)
		if _followers.has(id):
			_followers[id].reset()
	_interest_dirty = true
	return error


# Place one pending companion with bounded, physically validated candidates.
# Spawn near the leader's real feet, not the topmost column (saved positions
# may be inside a dungeon). Never expose a partly initialized squad.
func _companion_candidate(origin: Vector3, index: int) -> Vector3:
	var radius := 1
	while index >= 8 * radius:
		index -= 8 * radius
		radius += 1
	var offset: Vector2i
	if index < 2 * radius:
		offset = Vector2i(-radius + index, -radius)
	elif index < 4 * radius:
		offset = Vector2i(radius, -radius + index - 2 * radius)
	elif index < 6 * radius:
		offset = Vector2i(radius - (index - 4 * radius), radius)
	else:
		offset = Vector2i(-radius, radius - (index - 6 * radius))
	return origin + Vector3(offset.x, 0.1, offset.y)


func _place_companion(entity: RuntimeEntity, observer: Observer, store: Store, index: int, nearby: Array) -> bool:
	var at := _companion_candidate(observer.position, index)
	if not store.region_known(at):
		return false
	for other in nearby:
		if other != entity and other.ready and other.position.distance_squared_to(at) < 0.64:
			return false
	if not entity.motion.place(at):
		return false
	for other in nearby:
		if other != entity and other.ready and other.position.distance_squared_to(entity.position) < 0.64:
			return false
	entity.last_safe = entity.position
	entity.ready = true
	entity.facing = observer.controlled.facing
	return true


func _advance_squad_spawn(session: RefCounted, observer: Observer, store: Store) -> void:
	var squad: HeroSquad = _squads[session]
	var pending: Dictionary = _squad_pending[session]
	var slot := int(pending["remaining"][0])
	var entity := _entities.hero_at(squad.account_id, slot)
	if entity == null:
		return
	if int(pending["candidate"]) == 0:
		entity.motion.attach(store.physics.space)
	var nearby := _entities.in_world(observer.world_id)
	for _attempt in range(3):
		var index := int(pending["candidate"])
		pending["candidate"] = (index + 1) % 80
		if not _place_companion(entity, observer, store, index, nearby):
			continue
		pending["remaining"].pop_front()
		pending["candidate"] = 0
		if pending["remaining"].is_empty():
			_squad_pending.erase(session)
		return


# The capacity callback and physical mutation are synchronous on the
# authoritative thread. No invitation acceptance can interleave them.
func set_hero_active(session: RefCounted, params: Dictionary, permits: Callable) -> String:
	if params.size() != 3 or not Movement.integer(params.get("slot"), 0, HeroSquad.SIZE - 1) or not params.get("active") is bool or not Movement.integer(params.get("revision"), 1, Movement.MAX_SEQUENCE):
		return "invalid_arguments"
	var squad: HeroSquad = _squads.get(session)
	var observer: Observer = _observers.get(session)
	if squad == null or observer == null or not session.opened or squad.account_id != session.account_id or _squad_pending.has(session) or not observer.ready or observer.portal_pending:
		return "not_exploring"
	if int(params.revision) != squad.revision:
		return "stale_squad"
	var slot := int(params.slot)
	var active: bool = params.active
	if slot == squad.controlled_slot:
		return "controlled_hero_required"
	if squad.is_active(slot) == active:
		return ""
	var entity := _entities.hero_at(squad.account_id, slot)
	if entity == null or entity.id != squad.hero_id(slot) or entity.world_id != observer.world_id:
		return "invalid_hero_slot"
	var mask := (squad.active_mask() | (1 << slot)) if active else (squad.active_mask() & ~(1 << slot))
	if not permits.call(mask):
		return "party_full"
	if active:
		var store: Store = _stores[observer.world_id]
		var old_position := entity.position
		var old_vertical := entity.motion.vertical
		var old_grounded := entity.motion.grounded
		entity.motion.attach(store.physics.space)
		var nearby := _entities.in_world(observer.world_id)
		# Bounded synchronous placement: first ring only. Failed placement
		# does not consume group capacity or change the dormant hero.
		for index in range(8):
			if _place_companion(entity, observer, store, index, nearby):
				break
		if not entity.ready:
			entity.motion.close()
			entity.motion.position = old_position
			entity.motion.vertical = old_vertical
			entity.motion.grounded = old_grounded
			return "no_safe_companion_placement"
	else:
		_retire_companion(entity)
	var error := squad.set_active(slot, active, squad.revision)
	assert(error.is_empty())
	_interest_dirty = true
	return error


func has_squad(session: RefCounted) -> bool:
	return _squads.has(session)


func squad_controlled_slot(session: RefCounted) -> int:
	var squad: HeroSquad = _squads.get(session)
	return squad.controlled_slot if squad != null else 0


func can_trim_squad(session: RefCounted, mask: int) -> bool:
	var squad: HeroSquad = _squads.get(session)
	var observer: Observer = _observers.get(session)
	if squad == null:
		return true
	if observer == null or observer.portal_pending or _squad_pending.has(session) or not observer.ready:
		return false
	if (mask & squad.active_mask()) != mask or (mask & (1 << squad.controlled_slot)) == 0:
		return false
	for slot in range(HeroSquad.SIZE):
		if squad.is_active(slot) and (mask & (1 << slot)) == 0:
			var entity := _entities.hero_at(squad.account_id, slot)
			if entity == null or entity.id != squad.hero_id(slot) or not entity.ready:
				return false
	return true


# Call only after every affected squad passed can_trim_squad, without await.
func trim_squad(session: RefCounted, mask: int) -> void:
	var squad: HeroSquad = _squads.get(session)
	if squad == null:
		return
	for slot in range(HeroSquad.SIZE):
		if squad.is_active(slot) and (mask & (1 << slot)) == 0:
			var entity := _entities.hero_at(squad.account_id, slot)
			_retire_companion(entity)
			var error := squad.set_active(slot, false, squad.revision)
			assert(error.is_empty())
	_interest_dirty = true


func _retire_companion(entity: RuntimeEntity) -> void:
	if _followers.has(entity.id):
		_followers[entity.id].close()
		_followers.erase(entity.id)
	entity.ready = false
	entity.animation_speed = 0.0
	entity.motion.close()


func squad_mask(session: RefCounted) -> int:
	var squad: HeroSquad = _squads.get(session)
	return squad.active_mask() if squad != null else 1


func checkpoint_squad(session: RefCounted, worlds: RefCounted) -> void:
	_checkpoint(session, worlds)


func set_hero_mode(session: RefCounted, params: Dictionary) -> String:
	if params.size() != 3 or not Movement.integer(params.get("slot"), 0, HeroSquad.SIZE - 1) or not Movement.integer(params.get("mode"), 0, 1) or not Movement.integer(params.get("revision"), 1, Movement.MAX_SEQUENCE):
		return "invalid_arguments"
	var squad: HeroSquad = _squads.get(session)
	if squad == null or not session.opened or squad.account_id != session.account_id or _squad_pending.has(session):
		return "not_exploring"
	if not squad.is_active(int(params.slot)):
		return "inactive_hero"
	var error := squad.set_mode(int(params.slot), int(params.mode), int(params.revision))
	if error.is_empty() and _followers.has(squad.hero_id(int(params.slot))):
		_followers[squad.hero_id(int(params.slot))].reset()
	return error


func _neutral_squad_step(session: RefCounted, observer: Observer, store: Store) -> void:
	var squad: HeroSquad = _squads.get(session)
	if squad == null or _squad_pending.has(session):
		return
	var rank := 0
	for slot in range(HeroSquad.SIZE):
		var entity := _entities.hero_at(squad.account_id, slot)
		if entity == null or entity == observer.controlled or not entity.ready:
			continue
		if not _followers.has(entity.id):
			_followers[entity.id] = Follower.new(entity, store, navigation)
		var follower: Follower = _followers[entity.id]
		follower.step(observer.controlled, rank, squad.mode(slot) == HeroSquad.Mode.FOLLOW, _simulation_tick, _actors_by_world.get(entity.world_id, [] as Array[RuntimeEntity]))
		rank += 1


func _squad_view(session: RefCounted) -> Dictionary:
	var squad: HeroSquad = _squads.get(session)
	if squad == null:
		return {}
	var slots: Array[Dictionary] = []
	for slot in range(HeroSquad.SIZE):
		var entity := _entities.hero_at(squad.account_id, slot)
		if entity != null:
			var status := "controlled" if slot == squad.controlled_slot else ("inactive" if not squad.is_active(slot) else ("spawning" if not entity.ready else "following"))
			if slot != squad.controlled_slot and _followers.has(entity.id):
				status = _followers[entity.id].status
			slots.append({"slot": slot, "entity_id": entity.id, "ready": entity.ready and not _squad_pending.has(session), "mode": squad.mode(slot), "active": squad.is_active(slot), "status": status})
	return {"revision": squad.revision, "controlled_slot": squad.controlled_slot, "slots": slots}


func _position(value: Vector3) -> Array:
	return [value.x, value.y, value.z]


func _send(send: Callable, session: RefCounted, event: String, data: Dictionary) -> void:
	send.call(session, Protocol.make_notification(event, data))


# Godot's fixed 60 Hz physics callback drives authoritative motion. Streaming
# and snapshots have independent cadences and never multiply with catch-up.
func simulate(sessions: Array, worlds: RefCounted, send: Callable, transfer: Callable = Callable()) -> void:
	_simulation_tick += 1
	var sync_started := Time.get_ticks_usec() if _metrics_enabled else 0
	_sync_members(sessions, worlds, send)
	if _metrics_enabled:
		_sync_max_ms = maxf(_sync_max_ms, float(Time.get_ticks_usec() - sync_started) / 1000.0)
	# Spawn search can invoke relatively expensive capsule sweeps. Give one
	# unready observer a turn per tick, separately from every ready player.
	# Build the physical actor roster once per tick, never once per monster.
	_actors_by_world.clear()
	_heroes_by_world.clear()
	for session in _observers:
		var observer: Observer = _observers[session]
		if not observer.ready or observer.portal_pending or _squad_pending.has(session):
			continue
		if not _actors_by_world.has(observer.world_id):
			var actors: Array[RuntimeEntity] = _entities.in_world(observer.world_id)
			_actors_by_world[observer.world_id] = actors
			var heroes: Array[RuntimeEntity] = []
			_heroes_by_world[observer.world_id] = heroes
		var heroes: Array[RuntimeEntity] = _heroes_by_world[observer.world_id]
		var squad: HeroSquad = _squads.get(session)
		if squad == null:
			heroes.append(observer.controlled)
		else:
			for slot in range(HeroSquad.SIZE):
				var hero := _entities.hero_at(squad.account_id, slot)
				if hero != null and hero.ready and squad.is_active(slot):
					heroes.append(hero)
	var roster := _observers.keys()
	var spawn_session: RefCounted
	for _i in range(roster.size()):
		var candidate: RefCounted = roster[_spawn_cursor % roster.size()]
		_spawn_cursor = (_spawn_cursor + 1) % roster.size()
		var waiting: Observer = _observers[candidate]
		if (not waiting.ready or _squad_pending.has(candidate)) and not waiting.portal_pending:
			spawn_session = candidate
			break
	for session in roster:
		var observer: Observer = _observers[session]
		if observer.portal_pending or (not observer.ready and session != spawn_session):
			continue
		_peak_input_queue = maxi(_peak_input_queue, observer.pending_count())
		var previous := observer.position
		var was_ready := observer.ready
		var started := Time.get_ticks_usec() if _metrics_enabled else 0
		var store: Store = _stores[observer.world_id]
		if was_ready and _squad_pending.has(session):
			var pending: Dictionary = _squad_pending[session]
			if pending["deadline"] == 0:
				pending["deadline"] = Time.get_ticks_msec() + 15000
			if Time.get_ticks_msec() >= pending["deadline"]:
				_send(send, session, "exploration.error", {"message": "No safe placement for all active Heroes."})
				leave(session, worlds)
				continue
			if session == spawn_session or spawn_session == null:
				_advance_squad_spawn(session, observer, store)
			continue
		observer.step(store, TICK)
		_neutral_squad_step(session, observer, store)
		if _metrics_enabled:
			var elapsed_ms := float(Time.get_ticks_usec() - started) / 1000.0
			if was_ready:
				_motion_step_max_ms = maxf(_motion_step_max_ms, elapsed_ms)
			else:
				_spawn_step_max_ms = maxf(_spawn_step_max_ms, elapsed_ms)
		if transfer.is_valid() and was_ready and observer.ready and previous != observer.position and previous.distance_squared_to(observer.position) <= 2.25:
			_portal_entry(session, observer, worlds, previous, transfer, send)

	var monster_started := Time.get_ticks_usec() if _metrics_enabled else 0
	for id in _monsters:
		var actor := _entities.get_entity(id)
		if actor != null:
			_monsters[id].step(_heroes_by_world.get(actor.world_id, [] as Array[RuntimeEntity]), _simulation_tick, _actors_by_world.get(actor.world_id, [] as Array[RuntimeEntity]))

	if _metrics_enabled:
		_monster_step_max_ms = maxf(_monster_step_max_ms, float(Time.get_ticks_usec() - monster_started) / 1000.0)


# Service work is on the main thread (physics publication is not thread-safe),
# but is never multiplied by a physics catch-up burst. Use wall time and skip
# obsolete publication intervals instead of carrying accumulated debt.
func service(worlds: RefCounted, send: Callable) -> void:
	var started := Time.get_ticks_usec()
	if started >= _snapshot_due:
		_snapshot_due = _next_due(_snapshot_due, started, int(SNAPSHOT_INTERVAL * 1000000.0))
		_publish_players(send)
	if started >= _stream_due:
		_stream_due = _next_due(_stream_due, started, int(STREAM_INTERVAL * 1000000.0))
		var deadline := Time.get_ticks_usec() + STREAM_BUDGET_USEC
		# Reserve part of the shared budget for outbound work.
		_stream_chunks(worlds, send, deadline - int(STREAM_BUDGET_USEC / 3.0))
		if Time.get_ticks_usec() < deadline:
			_send_chunks(send, deadline)
		worlds.collect_positions()
	if started >= _checkpoint_due:
		_checkpoint_due = started + 5000000
		_retire_idle(worlds, started)
		for session in _observers:
			_checkpoint(session, worlds)
	navigation.service(Time.get_ticks_usec() + 1000)
	_service_max_ms = maxf(_service_max_ms, float(Time.get_ticks_usec() - started) / 1000.0)


# Keep the current World and both reciprocal destinations warm. The
# registry retains authoritative progress, membership and portal tables.
# Retirement only drops reproducible terrain data, never save data.
func _retire_idle(worlds: RefCounted, now: int) -> void:
	if _retire_task >= 0:
		if not WorkerThreadPool.is_task_completed(_retire_task):
			return
		WorkerThreadPool.wait_for_task_completion(_retire_task)
		_retire_task = -1
	if _preparing > 0 or not _entry_waiters.is_empty():
		return
	var protected := {}
	for observer: Observer in _observers.values():
		if observer.portal_pending:
			return
		protected[observer.world_id] = true
	for id in _stores:
		var world = worlds.world(id)
		if not world.members.is_empty():
			protected[id] = true
	# Compute the complete set before starting an idle timer. A prepared
	# neighbor without players does not itself pin its next neighbor.
	var keep := protected.duplicate()
	for id in protected:
		var world = worlds.world(id)
		keep[world.previous_id] = true
		keep[world.following_id] = true
	for id in _stores.keys():
		var store: Store = _stores[id]
		if keep.has(id) or not store.idle():
			_idle_since.erase(id)
			continue
		if not _idle_since.has(id):
			_idle_since[id] = now
		elif now - int(_idle_since[id]) >= IDLE_USEC:
			for entity in _entities.in_world(id):
				if _monsters.has(entity.id):
					_monsters[entity.id].close()
					_monsters.erase(entity.id)
				_entities.remove(entity.id)
			navigation.detach_region(id)
			var data := store.detach_layout()
			data.append(_city_content.get(id))
			_city_content.erase(id)
			_world_interests.erase(id)
			_idle_since.erase(id)
			_stores.erase(id)
			_fixture_retry.erase(id)
			# The physics space stays on this thread. Release potentially
			# large dictionaries away from the simulation, one World at a time.
			_retire_task = WorkerThreadPool.add_task(func() -> void: data.clear())
			return


static func _next_due(due: int, now: int, interval: int) -> int:
	# Keep phase without catch-up; work at most once per process callback.
	return now + interval if due == 0 else due + (int((now - due) / interval) + 1) * interval


func _sync_members(sessions: Array, worlds: RefCounted, send: Callable) -> void:
	var active: Dictionary = {}
	for session in sessions:
		active[session] = true
	for session in _observers.keys():
		if not active.has(session) or not session.opened or session.socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
			leave(session, worlds)
			continue
		var member = worlds.player(session.account_id)
		if member == null:
			leave(session, worlds)
			continue
		var observer: Observer = _observers[session]
		if observer.world_id != member.world_id:
			# An out-of-band membership change must never strand part of a squad
			# in the old World. Atomic migration belongs to the travel story.
			if _squads.has(session):
				_send(send, session, "exploration.error", {"message": "Squad travel is not available in this development build."})
				leave(session, worlds)
				continue
			if not _stores.has(member.world_id):
				_send(send, session, "exploration.error", {"message": "World was not prepared."})
				leave(session, worlds)
				continue
			var error := _connect_portals(worlds.world(member.world_id), worlds)
			if not error.is_empty():
				_send(send, session, "exploration.error", {"message": error})
				leave(session, worlds)
				continue
			_reset(session, observer, _stores[member.world_id], member.world_id, send, member.saved_position)


func _stream_chunks(worlds: RefCounted, send: Callable, deadline: int) -> void:
	var sessions := _observers.keys()
	for session in sessions:
		var observer: Observer = _observers[session]
		var store: Store = _stores[observer.world_id]
		# Observer replaces its ordered array only when interest changes.
		var previous: Array = observer.ordered_interest
		observer.interest(store, _radius)
		if not is_same(previous, observer.ordered_interest):
			_interest_dirty = true
	if _nav_interest_revision != navigation.interest_revision:
		_nav_interest_revision = navigation.interest_revision
		_interest_dirty = true
	var support := {}
	for session in _squads:
		var observer: Observer = _observers[session]
		var squad: HeroSquad = _squads[session]
		var store: Store = _stores[observer.world_id]
		var limit := Chunk.coordinate(Vector3(store.terrain.extent() - Vector3i.ONE))
		if not support.has(observer.world_id):
			support[observer.world_id] = {}
		for slot in range(HeroSquad.SIZE):
			var entity := _entities.hero_at(squad.account_id, slot)
			if entity == null or entity == observer.controlled or not entity.ready:
				continue
			var center := Chunk.coordinate(entity.position).clamp(Vector3i.ZERO, limit)
			for y in range(-1, 2):
				for z in range(-1, 2):
					for x in range(-1, 2):
						var coordinate := center + Vector3i(x, y, z)
						if coordinate == coordinate.clamp(Vector3i.ZERO, limit):
							support[observer.world_id][coordinate] = 1
	if support != _support_interests:
		_support_interests = support
		_interest_dirty = true
	if _interest_dirty:
		_world_interests.clear()
		for session in sessions:
			var observer: Observer = _observers[session]
			if not _world_interests.has(observer.world_id):
				_world_interests[observer.world_id] = {}
			var union: Dictionary = _world_interests[observer.world_id]
			for coordinate in observer.wanted:
				union[coordinate] = mini(int(union.get(coordinate, 999999)), int(observer.wanted[coordinate]))
		for region in _stores:
			var retained := navigation.interests(region)
			if retained.is_empty():
				continue
			if not _world_interests.has(region):
				_world_interests[region] = {}
			var union: Dictionary = _world_interests[region]
			for coordinate in retained:
				union[coordinate] = mini(int(union.get(coordinate, 999999)), int(retained[coordinate]))
		for id in _support_interests:
			if not _world_interests.has(id):
				_world_interests[id] = {}
			for coordinate in _support_interests[id]:
				var union: Dictionary = _world_interests[id]
				if not union.has(coordinate):
					union[coordinate] = _support_interests[id][coordinate]
		for union: Dictionary in _world_interests.values():
			union.make_read_only()
		_interest_dirty = false
	# Rotate world publication. All stores are eventually visited, even when
	# one collision build alone exceeds the soft deadline.
	var ids := _stores.keys()
	var collected := 0
	while collected < ids.size():
		var id: String = ids[_world_cursor % ids.size()]
		_world_cursor = (_world_cursor + 1) % ids.size()
		var store: Store = _stores[id]
		var wanted: Dictionary = _world_interests.get(id, {})
		var world = worlds.world(id)
		var update := store.refresh(world, _city_content.get(id, {}))
		if update.has("changed"):
			var changed: Dictionary = update["changed"]
			for session in sessions:
				var observer: Observer = _observers[session]
				if observer.world_id != id:
					continue
				for coordinate in changed:
					if observer.sent.has(coordinate):
						_send(send, session, "exploration.unload", {"world_id": id, "coordinate": Chunk.components(coordinate)})
						observer.sent.erase(coordinate)
				observer.recover_after_edit = true
				_publish_city(session, store, id, send)
		store.collect(wanted, deadline)
		collected += 1
		if Time.get_ticks_usec() >= deadline:
			break
	var in_flight := 0
	for store: Store in _stores.values():
		in_flight += store.pending.size()
	if in_flight < MAX_IN_FLIGHT and not ids.is_empty():
		for offset in range(ids.size()):
			if Time.get_ticks_usec() >= deadline:
				break
			var id: String = ids[_nav_generation_cursor % ids.size()]
			_nav_generation_cursor = (_nav_generation_cursor + 1) % ids.size()
			var store: Store = _stores[id]
			var requested := false
			for coordinate in navigation.interests(id):
				if Time.get_ticks_usec() >= deadline:
					break
				if store.can_request(coordinate):
					store.request(coordinate)
					in_flight += 1
					requested = true
					break
			if requested:
				break
	if sessions.is_empty():
		return
	# At most one job per observer turn, with a persistent rotating cursor.
	# A player with a permanently empty candidate list never blocks another.
	var misses := 0
	while in_flight < MAX_IN_FLIGHT and misses < sessions.size() and Time.get_ticks_usec() < deadline:
		var session = sessions[_generation_cursor % sessions.size()]
		_generation_cursor = (_generation_cursor + 1) % sessions.size()
		var observer: Observer = _observers[session]
		var store: Store = _stores[observer.world_id]
		if store.has_all(_world_interests[observer.world_id]):
			misses += 1
			continue
		var requested := false
		var count := observer.ordered_interest.size()
		for _candidate in range(count):
			if Time.get_ticks_usec() >= deadline:
				break
			var coordinate: Vector3i = observer.ordered_interest[observer.generation_cursor]
			observer.generation_cursor = (observer.generation_cursor + 1) % count
			if store.can_request(coordinate):
				store.request(coordinate)
				in_flight += 1
				requested = true
				break
		if not requested:
			for coordinate in _support_interests.get(observer.world_id, {}):
				if Time.get_ticks_usec() >= deadline:
					break
				if store.can_request(coordinate):
					store.request(coordinate)
					in_flight += 1
					requested = true
					break
		misses = 0 if requested else misses + 1
	_peak_generation_pending = maxi(_peak_generation_pending, in_flight)


func _send_chunks(send: Callable, deadline: int) -> void:
	var sessions := _observers.keys()
	var total := 0
	var unloaded := 0
	for _i in range(sessions.size()):
		if Time.get_ticks_usec() >= deadline:
			break
		var session = sessions[_send_cursor % sessions.size()]
		_send_cursor = (_send_cursor + 1) % sessions.size()
		var observer: Observer = _observers[session]
		var store: Store = _stores[observer.world_id]
		# Retire old interest before publishing new terrain. Reliable ordering
		# ensures unload precedes any subsequent replacement payload.
		var peer_unloaded := 0
		while not observer.retiring.is_empty():
			if unloaded >= MAX_UNLOADS_PER_PASS or peer_unloaded >= MAX_UNLOADS_PER_PEER or Time.get_ticks_usec() >= deadline:
				break
			var coordinate: Vector3i = observer.retiring.pop_back()
			if observer.sent.has(coordinate) and not observer.wanted.has(coordinate):
				_send(send, session, "exploration.unload", {"world_id": observer.world_id, "coordinate": Chunk.components(coordinate)})
				observer.sent.erase(coordinate)
				unloaded += 1
				peer_unloaded += 1
		# Do not grow the peer's resident set when retirements are backlogged.
		if not observer.retiring.is_empty() or observer.sent.size() == observer.wanted.size():
			continue
		var budget := MAX_CHUNKS_PER_PEER
		var count := observer.ordered_interest.size()
		for _candidate in range(count):
			if budget <= 0 or total >= MAX_CHUNKS_PER_PASS or Time.get_ticks_usec() >= deadline:
				break
			var coordinate: Vector3i = observer.ordered_interest[observer.delivery_cursor]
			observer.delivery_cursor = (observer.delivery_cursor + 1) % count
			if observer.sent.has(coordinate) or not store.is_ready(coordinate):
				continue
			var wire: String = store.chunks[coordinate]["wire"]
			var buffered: int = session.socket.get_current_outbound_buffered_amount()
			_peak_outbound_bytes = maxi(_peak_outbound_bytes, buffered)
			# Include payload and envelope before enqueueing. Reserve the rest
			# of the socket buffer for movement replies, snapshots and control.
			if buffered + wire.length() + 256 > CHUNK_BULK_BUFFER_BYTES:
				_chunk_backpressure += 1
				# Retry this payload first when the socket drains.
				observer.delivery_cursor = (observer.delivery_cursor + count - 1) % count
				break
			_send(send, session, "exploration.chunk", {"world_id": observer.world_id,
				"coordinate": Chunk.components(coordinate), "cells": wire})
			observer.sent[coordinate] = true
			budget -= 1
			total += 1
			_sent_chunks += 1
		if total >= MAX_CHUNKS_PER_PASS or Time.get_ticks_usec() >= deadline:
			break


func _publish_city(session: RefCounted, store: Store, id: String, send: Callable) -> void:
	var markers: Dictionary = {}
	if store.city != null:
		for key in store.city.markers:
			var marker: Dictionary = store.city.markers[key]
			markers[key] = {"position": _position(marker["position"]), "service": marker["service"], "name": marker["name"]}
	for site in store.terrain.exterior.sites:
		var active := store.completed.has(site["event"])
		var airport: bool = site.has("arrival")
		if active and not airport:
			continue
		var label := "Complete dungeon" if site.has("objective") else "Secure camp"
		if airport:
			label = "Travel by air" if active else "Build linked airports"
		markers[site["id"]] = {"position": _position(site.get("objective", site["marker"])), "service": "site", "name": label}
	_send(send, session, "city.changed", {"world_id": id, "markers": markers, "parcels": store.city.parcels if store.city != null else {}, "exits": store.city.exits if store.city != null else []})


func interact_site(session: RefCounted, worlds: RefCounted, send: Callable) -> String:
	var observer: Observer = _observers.get(session)
	if observer == null or not observer.ready or observer.portal_pending:
		return "not_exploring"
	var id := observer.world_id
	var store: Store = _stores[id]
	var world = worlds.world(id)
	for site in store.terrain.exterior.sites:
		if observer.position.distance_to(site.get("objective", site["marker"])) > 4.0:
			continue
		var event: String = site["event"]
		if world.completed.has(event):
			if not site.has("arrival"):
				continue
			return await _relocate(session, observer, worlds, send, site["arrival"])
		if event == "grand":
			var result: Dictionary = await worlds.complete_grand_dungeon(id)
			return result.get("error", "")
		if await worlds.complete_site(id, event) != OK:
			return "storage_unavailable"
		return ""
	return "interaction_out_of_range"


func _relocate(session: RefCounted, observer: Observer, worlds: RefCounted, send: Callable, arrival: Vector3) -> String:
	if _squads.has(session):
		return "squad_travel_not_available"
	var id := observer.world_id
	observer.portal_pending = true
	observer.reset_inputs()
	observer.direction = Vector2.ZERO
	observer.jump = false
	var error: String = await worlds.travel(session.account_id, id, arrival, true)
	if error.is_empty() and _observers.get(session) == observer:
		_reset(session, observer, _stores[id], id, send, arrival)
	observer.portal_pending = false
	return error


func construction(session: RefCounted, world: RefCounted, params: Dictionary, build: bool) -> Dictionary:
	if not _observers.has(session):
		return {"error": "not_exploring"}
	var observer: Observer = _observers[session]
	if not observer.ready or observer.world_id != world.definition.id:
		return {"error": "not_exploring"}
	var store: Store = _stores[observer.world_id]
	if not _city_content.has(observer.world_id) or store.city == null:
		return {"error": "unknown_city"}
	if not is_same(store.city_state, world.city_state) and store.city_state != world.city_state:
		return {"error": "city_update_pending"}
	var marker := store.city.nearest(observer.position)
	if marker.is_empty():
		return {"error": "interaction_out_of_range"}
	var definition: Dictionary = _city_content[observer.world_id]["data"]
	var state: Dictionary = CityState.initial() if world.city_state.is_empty() else world.city_state
	if not build:
		if not params.is_empty():
			return {"error": "invalid_arguments"}
		return {"entries": _entries(state, definition)}
	if params.size() != 2 or not params.get("building_id") is String or not (params.get("level") is int or params.get("level") is float):
		return {"error": "invalid_arguments"}
	var id: String = params["building_id"]
	if not definition["buildings"].has(id):
		return {"error": "unknown_building"}
	if float(params["level"]) != CityState.level(state, id) + 1:
		return {"error": "stale_construction"}
	var dimensions: Vector3i = store.terrain.dimensions
	var bounds := Rect2i(0, 0, dimensions.x, dimensions.z)
	var initial: Vector3 = store.terrain.spawn()
	var hall := Layout.hall_site(bounds, Vector2i(floori(initial.x), floori(initial.z)))
	if CityState.level(state, CityDefinition.HALL) > 0:
		hall = CityState.rectangle(state["buildings"][CityDefinition.HALL], Layout.HALL_SIZE)
	var elevation := store.city.elevation
	if store.completed != world.completed or store.exit_open != world.exit_open:
		return {"error": "stale_construction"}
	var cost := store.city.placement_cost(store.terrain, elevation)
	var candidate := CityState.construct(state, definition, hall, bounds, id, cost, Streets.TERRACED_GAP if store.terrain.floating else 4)
	if candidate.has("state"):
		candidate["state"]["road_history"] = store.city.growth_history()
	return candidate


func _entries(state: Dictionary, definition: Dictionary) -> Array:
	var entries: Array = []
	for id in definition["buildings"]:
		if CityState.level(state, CityDefinition.HALL) == 0 and id != CityDefinition.HALL:
			continue
		entries.append({"id": id, "name": "Archer Workshop" if id == "workshop" else id.replace("-", " ").capitalize(), "level": CityState.level(state, id), "error": CityState.construction_error(state, definition, id)})
	return entries


# Static demonstration entities are created once per loaded World, only
# after the existing collision data confirms a supported position.
func _ensure_fixtures(world_id: String) -> void:
	var now := Time.get_ticks_msec()
	if now < int(_fixture_retry.get(world_id, 0)):
		return
	_fixture_retry[world_id] = now + 1000
	var store: Store = _stores[world_id]
	var spawn := store.spawn()
	var existing := {}
	for entity in _entities.in_world(world_id):
		existing[entity.definition.id] = true
	for fixture in ["npc", "monster"]:
		if existing.has(fixture):
			continue
		var point := spawn + Vector3(3.0 if fixture == "npc" else -3.0, 0, 2.0)
		var x := floori(point.x)
		var z := floori(point.z)
		var extent: Vector3i = store.terrain.extent()
		if x < 0 or z < 0 or x >= extent.x or z >= extent.z or not store.region_known(point):
			continue
		var height := store.surface_at(x, z)
		if height <= 0:
			continue
		point = Vector3(x + 0.5, height + 0.04, z + 0.5)
		var profile := _monster_profile if fixture == "monster" else null
		var actor := _entities.spawn(Fixtures.definition(_fixture_catalog, fixture), world_id, point, "", store, -1, profile)
		if actor != null and fixture == "monster":
			actor.facing = atan2(spawn.x - actor.position.x, spawn.z - actor.position.z)
			_monsters[actor.id] = Monster.new(actor, store, navigation, _monster_config)


# Presentation samples do not participate in authoritative reconciliation.
# Millimetre position precision and centiradian facing are sufficient for
# remote interpolation. Keep the local prediction envelope lossless.
func _remote_position(value: Vector3) -> Array:
	return [snappedf(value.x, 0.001), snappedf(value.y, 0.001), snappedf(value.z, 0.001)]


func _entity_pose(entity: RuntimeEntity) -> int:
	if entity.motion == null:
		return 0
	if not entity.motion.grounded:
		return 3 if entity.motion.vertical > 0.15 else 4
	return 2 if entity.animation_speed > 4.5 else (1 if entity.animation_speed > 0.12 else 0)


func _publish_players(send: Callable) -> void:
	# Compute each position once, grouped by World and chunk.
	var occupied: Dictionary = {}
	var active_worlds: Dictionary = {}
	for session in _observers:
		var observer: Observer = _observers[session]
		if not observer.ready or observer.portal_pending or _squad_pending.has(session):
			continue
		active_worlds[observer.world_id] = true
		var store: Store = _stores[observer.world_id]
		var coordinate := Chunk.coordinate(observer.position).clamp(Vector3i.ZERO, Chunk.coordinate(Vector3(store.terrain.extent() - Vector3i.ONE)))
		if not occupied.has(observer.world_id):
			occupied[observer.world_id] = {}
		var buckets: Dictionary = occupied[observer.world_id]
		if not buckets.has(coordinate):
			buckets[coordinate] = []
		var squad: HeroSquad = _squads.get(session)
		# The private input epoch changes on selection; the remote interpolation
		# lifetime does not. Squad travel will explicitly rotate pose epochs.
		var pose_epoch := observer.controlled.id if squad != null else observer.epoch
		buckets[coordinate].append({"session": session, "data": {"name": session.name, "entity_id": observer.controlled.id, "model": observer.controlled.definition.model_id, "position": _remote_position(observer.position), "epoch": pose_epoch, "facing": snappedf(observer.controlled.facing, 0.01), "pose": _entity_pose(observer.controlled)}})
		if squad != null:
			for slot in range(HeroSquad.SIZE):
				var entity := _entities.hero_at(squad.account_id, slot)
				if entity == null or entity == observer.controlled or not entity.ready:
					continue
				var entity_coordinate := Chunk.coordinate(entity.position)
				if not buckets.has(entity_coordinate):
					buckets[entity_coordinate] = []
				var pose := _entity_pose(entity)
				buckets[entity_coordinate].append({"session": session, "data": {"name": session.name, "entity_id": entity.id, "model": entity.definition.model_id, "position": _remote_position(entity.position), "epoch": entity.id, "facing": snappedf(entity.facing, 0.01), "pose": pose}})
	for world_id in active_worlds:
		_ensure_fixtures(world_id)
		var buckets: Dictionary = occupied[world_id]
		for entity in _entities.in_world(world_id):
			if entity.definition.kind == EntityDefinition.HERO or not entity.ready:
				continue
			var coordinate := Chunk.coordinate(entity.position)
			if not buckets.has(coordinate):
				buckets[coordinate] = []
			buckets[coordinate].append({"session": null, "data": {"name": entity.definition.display_name, "entity_id": entity.id, "model": entity.definition.model_id, "position": _remote_position(entity.position), "epoch": entity.id, "facing": snappedf(entity.facing, 0.01), "pose": _entity_pose(entity)}})
	var now := Time.get_ticks_msec()
	for session in _observers:
		if session.socket.get_current_outbound_buffered_amount() > 32000:
			continue
		var observer: Observer = _observers[session]
		var players: Array[Dictionary] = []
		var buckets: Dictionary = occupied.get(observer.world_id, {})
		var smaller: Dictionary = buckets if buckets.size() < observer.sent.size() else observer.sent
		for coordinate in smaller:
			if not observer.sent.has(coordinate) or not buckets.has(coordinate):
				continue
			for remote in buckets[coordinate]:
				if remote["data"]["entity_id"] != observer.controlled.id:
					players.append(remote["data"])
		var snapshot := {"world_id": observer.world_id, "entity_id": observer.controlled.id, "position": _position(observer.position), "ready": observer.ready and not observer.portal_pending and not _squad_pending.has(session), "players": players,
			"epoch": observer.epoch, "ack": observer.acknowledged, "vertical": observer.motion.vertical, "grounded": observer.motion.grounded, "facing": observer.controlled.facing}
		if _squads.has(session):
			snapshot["squad"] = _squad_view(session)
		if snapshot == observer.last_snapshot and now - observer.snapshot_at < SNAPSHOT_HEARTBEAT_MS:
			continue
		var previous_ids := {}
		for entity in observer.last_snapshot.get("players", []):
			previous_ids[entity["entity_id"]] = true
		for entity in players:
			previous_ids.erase(entity["entity_id"])
		observer.last_snapshot = snapshot.duplicate()
		snapshot["removed"] = previous_ids.keys()
		snapshot["tick"] = _simulation_tick
		# A complete visibility set is authoritative, never truncate it. For
		# large crowds, deliver ordered pieces that the client assembles atomically.
		# Authenticated names are bounded; twelve entries are less than the
		# 16 KiB protocol limit even at maximum escaped lengths. Avoid
		# serializing the same full packet twice on every observer tick.
		if players.size() <= 12:
			_send(send, session, "exploration.players", snapshot)
		else:
			var count := ceili(float(players.size()) / 12.0)
			for index in range(count):
				var piece := snapshot.duplicate()
				piece["players"] = players.slice(index * 12, (index + 1) * 12)
				piece["part"] = index
				piece["parts"] = count
				_send(send, session, "exploration.players", piece)
		observer.snapshot_at = now


func _checkpoint(session: RefCounted, worlds: RefCounted) -> void:
	var observer: Observer = _observers.get(session)
	if observer != null and observer.last_safe is Vector3:
		worlds.checkpoint(session.account_id, observer.world_id, observer.last_safe, squad_mask(session) if _squads.has(session) else -1)


func leave(session: RefCounted, worlds: RefCounted) -> void:
	if not _observers.has(session):
		return
	_checkpoint(session, worlds)
	var observer: Observer = _observers[session]
	_observers.erase(session)
	if _squads.has(session):
		for slot in range(HeroSquad.SIZE):
			var id: String = _squads[session].hero_id(slot)
			if _followers.has(id):
				_followers[id].close()
				_followers.erase(id)
		_entities.release_squad(_squads[session])
		_squads.erase(session)
		_squad_pending.erase(session)
	else:
		_entities.remove(observer.controlled.id)
	_interest_dirty = true


func ready_count() -> int:
	var ready := 0
	for session in _observers:
		var observer: Observer = _observers[session]
		ready += int(observer.ready and not _squad_pending.has(session))
	return ready


func runtime_stats() -> Dictionary:
	var monster_decisions := 0
	var monster_los_checks := 0
	for monster: Monster in _monsters.values():
		monster_decisions += monster.decisions
		monster_los_checks += monster.los_checks
	var chunks := 0
	var pending := 0
	var dirty := 0
	for store: Store in _stores.values():
		chunks += store.chunks.size()
		pending += store.pending.size()
		dirty += store.dirty_count()
	return {"observers": _observers.size(), "entities": _entities.size(), "ready": ready_count(), "worlds": _stores.size(),
		"squads": _squads.size(), "owned_heroes": _squads.size() * HeroSquad.SIZE if _squad_enabled else _observers.size(),
		"follower_controllers": _followers.size(), "monster_controllers": _monsters.size(), "monster_decisions": monster_decisions, "monster_los_checks": monster_los_checks, "monster_step_max_ms": _monster_step_max_ms, "navigation": navigation.stats(),
		"chunks": chunks, "generation_pending": pending, "collision_dirty": dirty,
		"layout_pending": _layout_tasks.size(), "peak_layout_pending": _peak_layout_pending,
		"layout_max_ms": _layout_max_ms, "service_max_ms": _service_max_ms,
		"reset_max_ms": _reset_max_ms, "spawn_step_max_ms": _spawn_step_max_ms, "motion_step_max_ms": _motion_step_max_ms, "sync_max_ms": _sync_max_ms,
		"peak_input_queue": _peak_input_queue, "peak_generation_pending": _peak_generation_pending,
		"peak_outbound_bytes": _peak_outbound_bytes, "chunk_backpressure": _chunk_backpressure,
		"chunks_sent_total": _sent_chunks}


func shutdown(worlds: RefCounted) -> void:
	_closing = true
	if _retire_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_retire_task)
		_retire_task = -1
	_idle_since.clear()
	_city_content.clear()
	for pending in _layout_tasks.values():
		WorkerThreadPool.wait_for_task_completion(pending["task"])
	_layout_tasks.clear()
	_layout_errors.clear()
	for session in _observers.keys():
		leave(session, worlds)
	for monster in _monsters.values():
		monster.close()
	_monsters.clear()
	_actors_by_world.clear()
	_heroes_by_world.clear()
	_entities.close()
	navigation.close()
	for store in _stores.values():
		store.shutdown()
	_stores.clear()
	_observers.clear()
	_world_interests.clear()
	_interest_dirty = true
