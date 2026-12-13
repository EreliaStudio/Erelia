extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Protocol = preload("res://shared/protocol.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const MAX_IN_FLIGHT := 2
const TICK := 0.05

var _root := ""
var _catalog: Dictionary = {}
var _geometry := Geometry.new()
var _radius := Observer.RADIUS
var _checkpoint_clock := 0.0
var _stores: Dictionary = {}
var _observers: Dictionary = {}
var _clock := 0.0
var _snapshot_clock := 0.0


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


func _store(world: RefCounted) -> Dictionary:
	var id: String = world.definition.id
	if not _stores.has(id):
		var store := Store.new()
		store.geometry = _geometry
		var error := store.terrain.configure(_root, world.definition.generation, world.definition.seed, _catalog)
		if not error.is_empty():
			return {"error": error}
		_stores[id] = store
	return {"store": _stores[id]}


func enter(session: RefCounted, world: RefCounted, revision: String, send: Callable, saved: Variant = null) -> String:
	if _catalog.has("error") or revision != _catalog.get("revision"):
		return "content_mismatch"
	if _observers.has(session):
		return "already_exploring"
	var result := _store(world)
	if result.has("error"):
		push_warning(str(result["error"]))
		return "invalid_terrain"
	var observer := Observer.new()
	_observers[session] = observer
	_reset(session, observer, result["store"], world.definition.id, send, saved)
	return ""


func _reset(session: RefCounted, observer: Observer, store: Store, id: String, send: Callable, saved: Variant = null) -> void:
	var spawn := store.terrain.spawn()
	var occupied := 0
	for other in _observers:
		if other != session and _observers[other].world_id == id:
			occupied += 1
	# Small deterministic offset so the initial demonstration does not
	# superimpose every capsule at exactly the same position.
	spawn.x = clampf(spawn.x + 2.0 * (occupied % 4), 0.5, store.terrain.dimensions.x - 0.5)
	spawn.z = clampf(spawn.z + 2.0 * int(occupied / 4), 0.5, store.terrain.dimensions.z - 0.5)
	spawn.y = store.terrain.surface_at(floori(spawn.x), floori(spawn.z))
	if spawn.y <= 0 or (store.terrain.floating and not store.terrain.layout.spawn_reserved(floori(spawn.x), floori(spawn.z))):
		spawn = store.terrain.spawn()
	observer.reset(id, spawn, store, saved)
	_send(send, session, "exploration.reset", {"world_id": id, "position": _position(observer.position),
		"size": Chunk.components(store.terrain.dimensions), "radius": Chunk.components(_radius)})


func input(session: RefCounted, params: Dictionary) -> String:
	if not _observers.has(session):
		return "not_exploring"
	if params.size() != 3 or not params.get("jump") is bool:
		return "invalid_arguments"
	for key in ["x", "z"]:
		var value: Variant = params.get(key)
		if not (value is int or value is float) or not is_finite(float(value)) or absf(float(value)) > 1:
			return "invalid_arguments"
	var observer: Observer = _observers[session]
	observer.input(Vector2(params["x"], params["z"]), params["jump"])
	return ""


func _position(value: Vector3) -> Array:
	return [value.x, value.y, value.z]


func _send(send: Callable, session: RefCounted, event: String, data: Dictionary) -> void:
	send.call(session, Protocol.make_notification(event, data))


func update(delta: float, sessions: Array, worlds: RefCounted, send: Callable) -> void:
	_clock = minf(_clock + delta, TICK * 4)
	_snapshot_clock += delta
	_checkpoint_clock += delta
	if _clock < TICK:
		return
	var steps := floori(_clock / TICK)
	_clock -= steps * TICK
	var interests: Dictionary = {}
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
			var result := _store(worlds.world(member.world_id))
			if result.has("error"):
				_send(send, session, "exploration.error", {"message": str(result["error"])})
				leave(session, worlds)
				continue
			_reset(session, observer, result["store"], member.world_id, send)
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
		store.collect(wanted)
		in_flight += store.pending.size()
		for coordinate in wanted:
			if store.can_request(coordinate):
				candidates.append({"world": id, "coordinate": coordinate, "priority": wanted[coordinate]})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["priority"] < b["priority"])
	for candidate in candidates:
		if in_flight >= MAX_IN_FLIGHT:
			break
		_stores[candidate["world"]].request(candidate["coordinate"])
		in_flight += 1
	for session in _observers:
		var observer: Observer = _observers[session]
		var store: Store = _stores[observer.world_id]
		for step_index in range(steps):
			observer.step(store, TICK)
		# Stream only desired chunks. No client can request arbitrary coordinates.
		for coordinate in observer.sent.keys():
			if not observer.wanted.has(coordinate):
				_send(send, session, "exploration.unload", {"world_id": observer.world_id, "coordinate": Chunk.components(coordinate)})
				observer.sent.erase(coordinate)
		var ordered := observer.wanted.keys()
		ordered.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return observer.wanted[a] < observer.wanted[b])
		var budget := 3
		for coordinate in ordered:
			if budget <= 0 or session.socket.get_current_outbound_buffered_amount() > 32000:
				break
			if observer.sent.has(coordinate) or not store.chunks.has(coordinate):
				continue
			_send(send, session, "exploration.chunk", {"world_id": observer.world_id,
				"coordinate": Chunk.components(coordinate), "cells": store.chunks[coordinate]["wire"]})
			observer.sent[coordinate] = true
			budget -= 1
	if _checkpoint_clock >= 5.0:
		_checkpoint_clock = 0.0
		for session in _observers:
			_checkpoint(session, worlds)
	worlds.collect_positions()
	if _snapshot_clock >= TICK:
		_snapshot_clock = 0.0
		_publish_players(send)


func _publish_players(send: Callable) -> void:
	for session in _observers:
		var observer: Observer = _observers[session]
		var players: Array[Dictionary] = []
		for other in _observers:
			var remote: Observer = _observers[other]
			if other == session or not remote.ready or remote.world_id != observer.world_id:
				continue
			var store: Store = _stores[observer.world_id]
			var coordinate := Chunk.coordinate(remote.position).clamp(Vector3i.ZERO, Chunk.coordinate(Vector3(store.terrain.dimensions - Vector3i.ONE)))
			if not observer.sent.has(coordinate):
				continue
			players.append({"name": other.name, "position": _position(remote.position)})
		_send(send, session, "exploration.players", {"world_id": observer.world_id,
			"position": _position(observer.position), "ready": observer.ready, "players": players})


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


func shutdown(worlds: RefCounted) -> void:
	for session in _observers.keys():
		leave(session, worlds)
	for store in _stores.values():
		store.shutdown()
	_stores.clear()
	_observers.clear()
