extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Protocol = preload("res://shared/protocol.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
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

var _root := ""
var _catalog: Dictionary = {}
var _geometry := Geometry.new()
var _radius := Observer.RADIUS
var _checkpoint_clock := 0.0
var _stores: Dictionary = {}
var _layout_tasks: Dictionary = {}
var _layout_errors: Dictionary = {}
var _closing := false
var _observers: Dictionary = {}
var _stream_clock := 0.0
var _snapshot_clock := 0.0
var _simulation_tick := 0
var _city_content: Dictionary = {}


func configure(root: String) -> String:
	_root = root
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
		"state": world.city_state.duplicate(true),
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
	return {"terrain": terrain, "overlay": overlay, "content": content}


func _publish_layout(snapshot: Dictionary, result: Dictionary) -> Dictionary:
	if result.has("error"):
		return result
	var id: String = snapshot["id"]
	if not _stores.has(id):
		var store := Store.new()
		store.geometry = _geometry
		store.terrain = result["terrain"]
		if result["overlay"] != null:
			store.replace_city(result["overlay"], snapshot["state"])
			store.completed = snapshot["events"].duplicate()
			store.exit_open = snapshot["open"]
		if snapshot["city"]:
			_city_content[id] = result["content"]
		_stores[id] = store
	return {"store": _stores[id]}


# Direct metadata callers use the same builder synchronously. The live
# server prepares the current World and its reciprocal targets first.
func _store(world: RefCounted) -> Dictionary:
	var id: String = world.definition.id
	if _stores.has(id):
		return {"store": _stores[id]}
	var snapshot := _layout_input(world)
	return _publish_layout(snapshot, _build_layout(snapshot))


func prepare(world: RefCounted, worlds: RefCounted, tree: SceneTree) -> String:
	var error := await _prepare_store(world, tree)
	if not error.is_empty():
		return error
	for destination: String in [world.previous_id, world.following_id]:
		if destination.is_empty():
			continue
		error = await _prepare_store(worlds.world(destination), tree)
		if not error.is_empty():
			return error
	return ""


# Coalesce simultaneous requests for the same World. Polling a worker
# yields to the network loop, including authentication and pings.
func _prepare_store(world: RefCounted, tree: SceneTree) -> String:
	var id: String = world.definition.id
	while not _closing:
		if _stores.has(id):
			return ""
		if not _layout_tasks.has(id):
			var snapshot := _layout_input(world)
			if _layout_errors.has(id) and _layout_errors[id]["snapshot"] == snapshot:
				return str(_layout_errors[id]["error"])
			var output: Array[Dictionary] = [{}]
			var task := WorkerThreadPool.add_task(func() -> void:
				output[0] = _build_layout(snapshot))
			_layout_tasks[id] = {"task": task, "snapshot": snapshot, "output": output}
		var pending: Dictionary = _layout_tasks[id]
		if not WorkerThreadPool.is_task_completed(pending["task"]):
			await tree.process_frame
			continue
		WorkerThreadPool.wait_for_task_completion(pending["task"])
		_layout_tasks.erase(id)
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
	var source := _store(world)
	if source.has("error"):
		return str(source["error"])
	var store: Store = source["store"]
	var table := PortalTable.new()
	for portal in store.terrain.portals:
		var destination_id: String = portal["destination"]
		var destination := _store(worlds.world(destination_id))
		if destination.has("error"):
			return str(destination["error"])
		var target: Store = destination["store"]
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


func enter(session: RefCounted, world: RefCounted, revision: String, send: Callable, saved: Variant = null, worlds: RefCounted = null) -> String:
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
	var observer := Observer.new()
	_observers[session] = observer
	_reset(session, observer, result["store"], world.definition.id, send, saved)
	return ""


func _reset(session: RefCounted, observer: Observer, store: Store, id: String, send: Callable, saved: Variant = null) -> void:
	var spawn := store.spawn()
	var occupied := 0
	for other in _observers:
		if other != session and _observers[other].world_id == id:
			occupied += 1
	# Small deterministic offset so the initial demonstration does not
	# superimpose every capsule at exactly the same position.
	spawn.x = clampf(spawn.x + 2.0 * (occupied % 4), 0.5, store.terrain.dimensions.x - 0.5)
	spawn.z = clampf(spawn.z + 2.0 * int(occupied / 4), 0.5, store.terrain.dimensions.z - 0.5)
	spawn.y = store.surface_at(floori(spawn.x), floori(spawn.z))
	if spawn.y <= 0 or (store.terrain.floating and not store.terrain.layout.spawn_reserved(floori(spawn.x), floori(spawn.z))):
		spawn = store.spawn()
	observer.reset(id, spawn, store, saved)
	var reset := {"world_id": id, "position": _position(observer.position),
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


func input(session: RefCounted, params: Dictionary) -> String:
	if not _observers.has(session):
		return "not_exploring"
	if not Movement.valid(params):
		return "invalid_arguments"
	var observer: Observer = _observers[session]
	if params.has("sequence"):
		return observer.enqueue(params)
	if observer.sequenced:
		return "sequenced_movement_required"
	observer.input(Movement.direction(params), params["jump"])
	return ""


func _position(value: Vector3) -> Array:
	return [value.x, value.y, value.z]


func _send(send: Callable, session: RefCounted, event: String, data: Dictionary) -> void:
	send.call(session, Protocol.make_notification(event, data))


# Godot's fixed 60 Hz physics callback drives authoritative motion. Streaming
# and snapshots have independent cadences and never multiply with catch-up.
func update(delta: float, sessions: Array, worlds: RefCounted, send: Callable, transfer: Callable = Callable()) -> void:
	_simulation_tick += 1
	_sync_members(sessions, worlds, send)
	for session in _observers:
		var observer: Observer = _observers[session]
		if observer.portal_pending:
			continue
		var previous := observer.position
		var was_ready := observer.ready
		observer.step(_stores[observer.world_id], TICK)
		if transfer.is_valid() and was_ready and observer.ready and previous.distance_to(observer.position) <= 1.5:
			_portal_entry(session, observer, worlds, previous, transfer, send)
	_stream_clock += delta
	_snapshot_clock += delta
	_checkpoint_clock += delta
	if _stream_clock + 0.000001 >= STREAM_INTERVAL:
		_stream_clock = maxf(0.0, _stream_clock - STREAM_INTERVAL)
		_stream_chunks(worlds, send)
		_send_chunks(send)
		worlds.collect_positions()
	if _checkpoint_clock >= 5.0:
		_checkpoint_clock = 0.0
		for session in _observers:
			_checkpoint(session, worlds)
	if _snapshot_clock + 0.000001 >= SNAPSHOT_INTERVAL:
		_snapshot_clock = maxf(0.0, _snapshot_clock - SNAPSHOT_INTERVAL)
		_publish_players(send)


func _sync_members(sessions: Array, worlds: RefCounted, send: Callable) -> void:
	for session in _observers.keys():
		if not sessions.has(session) or not session.opened or session.socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
			leave(session, worlds)
			continue
		var member = worlds.player(session.account_id)
		if member == null:
			leave(session, worlds)
			continue
		var observer: Observer = _observers[session]
		if observer.world_id != member.world_id:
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


func _stream_chunks(worlds: RefCounted, send: Callable) -> void:
	var interests: Dictionary = {}
	for session in _observers:
		var observer: Observer = _observers[session]
		var store: Store = _stores[observer.world_id]
		observer.interest(store, _radius)
		if not interests.has(observer.world_id):
			interests[observer.world_id] = {}
		var union: Dictionary = interests[observer.world_id]
		for coordinate in observer.wanted:
			union[coordinate] = mini(int(union.get(coordinate, 999999)), int(observer.wanted[coordinate]))
	var in_flight := 0
	var candidates: Array[Dictionary] = []
	for id in _stores:
		var store: Store = _stores[id]
		var wanted: Dictionary = interests.get(id, {})
		var world = worlds.world(id)
		var update := store.refresh(world, _city_content.get(id, {}))
		if update.has("changed"):
			var changed: Dictionary = update["changed"]
			for session in _observers:
				var observer: Observer = _observers[session]
				if observer.world_id != id:
					continue
				for coordinate in changed:
					if observer.sent.has(coordinate):
						_send(send, session, "exploration.unload", {"world_id": id, "coordinate": Chunk.components(coordinate)})
						observer.sent.erase(coordinate)
				observer.recover_after_edit = true
				_publish_city(session, store, id, send)
		store.collect(wanted)
		in_flight += store.pending.size()
	if in_flight >= MAX_IN_FLIGHT:
		return
	for id in interests:
		var store: Store = _stores[id]
		var wanted: Dictionary = interests[id]
		for coordinate in wanted:
			if store.can_request(coordinate):
				candidates.append({"world": id, "coordinate": coordinate, "priority": wanted[coordinate]})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["priority"] < b["priority"])
	for candidate in candidates:
		if in_flight >= MAX_IN_FLIGHT:
			break
		_stores[candidate["world"]].request(candidate["coordinate"])
		in_flight += 1


func _send_chunks(send: Callable) -> void:
	for session in _observers:
		var observer: Observer = _observers[session]
		var store: Store = _stores[observer.world_id]
		# Stream only desired chunks. No client can request arbitrary coordinates.
		for coordinate in observer.sent.keys():
			if not observer.wanted.has(coordinate):
				_send(send, session, "exploration.unload", {"world_id": observer.world_id, "coordinate": Chunk.components(coordinate)})
				observer.sent.erase(coordinate)
		var budget := 3
		for coordinate in observer.ordered_interest:
			if budget <= 0 or session.socket.get_current_outbound_buffered_amount() > 32000:
				break
			if observer.sent.has(coordinate) or not store.is_ready(coordinate):
				continue
			_send(send, session, "exploration.chunk", {"world_id": observer.world_id,
				"coordinate": Chunk.components(coordinate), "cells": store.chunks[coordinate]["wire"]})
			observer.sent[coordinate] = true
			budget -= 1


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
	if store.city_state != world.city_state:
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
	var cost := Layout.parcel_cost(store.terrain, elevation, store.city.road_footprint())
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


func _publish_players(send: Callable) -> void:
	# Compute each remote position only once, grouped by World and chunk.
	# Observers only enumerate occupied buckets intersecting their interests.
	var occupied: Dictionary = {}
	for session in _observers:
		var observer: Observer = _observers[session]
		if not observer.ready:
			continue
		var store: Store = _stores[observer.world_id]
		var coordinate := Chunk.coordinate(observer.position).clamp(Vector3i.ZERO, Chunk.coordinate(Vector3(store.terrain.extent() - Vector3i.ONE)))
		if not occupied.has(observer.world_id):
			occupied[observer.world_id] = {}
		var buckets: Dictionary = occupied[observer.world_id]
		if not buckets.has(coordinate):
			buckets[coordinate] = []
		buckets[coordinate].append({"session": session, "data": {"name": session.name, "position": _position(observer.position), "epoch": observer.epoch}})
	var now := Time.get_ticks_msec()
	for session in _observers:
		# Transient snapshots need not grow a reliable WebSocket backlog.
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
				if remote["session"] != session:
					players.append(remote["data"])
		var snapshot := {"world_id": observer.world_id, "position": _position(observer.position), "ready": observer.ready and not observer.portal_pending, "players": players,
			"epoch": observer.epoch, "ack": observer.acknowledged, "vertical": observer.motion.vertical, "grounded": observer.motion.grounded}
		if snapshot == observer.last_snapshot and now - observer.snapshot_at < SNAPSHOT_HEARTBEAT_MS:
			continue
		observer.last_snapshot = snapshot.duplicate()
		snapshot["tick"] = _simulation_tick
		_send(send, session, "exploration.players", snapshot)
		observer.snapshot_at = now


func _checkpoint(session: RefCounted, worlds: RefCounted) -> void:
	var observer: Observer = _observers.get(session)
	if observer != null and observer.last_safe is Vector3:
		worlds.checkpoint(session.account_id, observer.world_id, observer.last_safe)


func leave(session: RefCounted, worlds: RefCounted) -> void:
	if not _observers.has(session):
		return
	_checkpoint(session, worlds)
	_observers[session].close()
	_observers.erase(session)


func ready_count() -> int:
	var ready := 0
	for observer: Observer in _observers.values():
		ready += int(observer.ready)
	return ready


func runtime_stats() -> Dictionary:
	var chunks := 0
	var pending := 0
	var dirty := 0
	for store: Store in _stores.values():
		chunks += store.chunks.size()
		pending += store.pending.size()
		dirty += store.dirty_count()
	return {"observers": _observers.size(), "ready": ready_count(), "worlds": _stores.size(),
		"chunks": chunks, "generation_pending": pending, "collision_dirty": dirty,
		"layout_pending": _layout_tasks.size()}


func shutdown(worlds: RefCounted) -> void:
	_closing = true
	for pending in _layout_tasks.values():
		WorkerThreadPool.wait_for_task_completion(pending["task"])
	_layout_tasks.clear()
	_layout_errors.clear()
	for session in _observers.keys():
		leave(session, worlds)
	for store in _stores.values():
		store.shutdown()
	_stores.clear()
	_observers.clear()
