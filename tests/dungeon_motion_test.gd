extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://applications/server/world/character_motion.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Passage = preload("res://shared/voxel/dungeon_passage.gd")
const Drop = preload("res://shared/voxel/dungeon_drop.gd")
const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Sites = preload("res://shared/voxel/world_sites.gd")
const Portal = preload("res://shared/voxel/portal_layout.gd")
const ROOT := "res://content"
const START := Vector3i(79, 32, 79)
const CENTER := Vector3(0.5, 0, 0.5)
const DELTA := 0.05
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]

var _geometry := Geometry.new()
var _store := Store.new()
var _motion := Motion.new()
var _catalog: Dictionary


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var workspace := OS.get_environment("TEST_STUDIO_ROOT") if "--studio-authored" in OS.get_cmdline_user_args() else ""
	var content_root := ROOT if workspace.is_empty() else workspace
	_catalog = Chunk.catalog(content_root)
	if _catalog.has("error"):
		_fail(str(_catalog.error))
		return
	var error := _geometry.configure(content_root, _catalog["references"])
	if not error.is_empty():
		_fail(error)
		return
	_store.geometry = _geometry
	_store.terrain.dimensions = Vector3i(256, 128, 256)
	_store.terrain.flat = true
	if "--studio-authored" in OS.get_cmdline_user_args():
		if workspace.is_empty() or not await _generated("dungeons/evidence-dungeon.json", "composite-5", workspace, false):
			_fail("Studio-authored dungeon physical routes")
			return
		_motion.close()
		_store.shutdown()
		print("STUDIO_AUTHORED_DUNGEON_MOTION_PASSED")
		quit()
		return
	for direction: Vector2i in DIRECTIONS:
		if not await _stairs(direction):
			_fail("stair ascent/descent: " + str(direction))
			return
	if not await _drops():
		_fail("four-level shafts")
		return
	if not await _authored_volume():
		_fail("authored multi-level volume and sealed sockets")
		return
	if not await _detour_corridor():
		_fail("physical detour corridor")
		return
	for name in ["ruins", "vault", "gallery", "cloister", "sanctum", "citadel", "octotile-demo", "composite-demo"]:
		var reference := "dungeons/%s.json" % name
		for seed in ["ere-21", "ere-21-alternate"]:
			if not await _generated(reference, seed):
				_fail("generated dungeon: %s seed=%s" % [reference, seed])
				return
	_motion.close()
	_store.shutdown()
	print("DUNGEON_MOTION_TEST_PASSED")
	quit()


# Use the production placement and chunk collision builders, including
# occlusion across seams. Only the location in empty space is a fixture.
func _mount(placements: Array[Dictionary]) -> void:
	_motion.close()
	_store.shutdown()
	var patches := Portal.patches(placements, {}, _catalog["codes"])
	var chunks: Dictionary = {}
	for coordinate in patches:
		chunks[coordinate] = Portal.apply(Chunk.empty(), patches[coordinate])
	for coordinate in chunks:
		var neighbors: Dictionary = {}
		for direction: Vector3i in Geometry.DIRECTIONS:
			if chunks.has(coordinate + direction):
				neighbors[direction] = chunks[coordinate + direction]
		var bytes: PackedByteArray = chunks[coordinate]
		_store._publish(coordinate, bytes, Chunk.wire(bytes), _geometry.faces(bytes, neighbors))
	_motion.attach(_store.physics.space)
	await physics_frame
	await physics_frame


func _compose(composer: Composer, plan: Dictionary) -> Dictionary:
	var sites := Sites.new()
	sites._composer = composer
	sites._size = _store.terrain.dimensions
	var site := {}
	var error := sites._interior(site, plan, START)
	return site if error.is_empty() else {"error": error}


func _place(point: Vector3i) -> bool:
	return _motion.place(Vector3(point) + CENTER + Vector3.UP * 0.04)


# The production controller performs every movement and collision query.
# Static geometry is synchronized on physics frames before any route.
# No position writes, jumps, or teleportation between waypoints are used.
func _walk(target: Vector3i) -> bool:
	var destination := Vector2(target.x + 0.5, target.z + 0.5)
	var minimum := minf(_motion.position.y, target.y) - 2.0
	for tick in range(1000):
		var offset := destination - Vector2(_motion.position.x, _motion.position.z)
		if offset.length() <= 0.025:
			for settle in range(24):
				_motion.step(Vector2.ZERO, false, DELTA)
				if _motion.grounded:
					break
			if _motion.grounded and absf(_motion.position.y - target.y) <= 0.55:
				return true
			break
		_motion.step(offset.limit_length(Motion.SPEED * DELTA) / (Motion.SPEED * DELTA), false, DELTA)
		if _motion.position.y < minimum:
			break
	print("WALK_FAILED target=", target, " actual=", _motion.position)
	return false


func _stairs(direction: Vector2i) -> bool:
	var composer := Composer.new(ROOT)
	var room := Room.read(composer.asset("prefabs/room-hall.json"))
	if room.has("error"):
		return false
	var entries: Array[Dictionary] = [
		{"room": room, "origin": Vector2i.ZERO, "level": 0, "turns": 0, "used": {direction * Room.HALF: true}},
		{"room": room, "origin": direction * 3, "level": 1, "turns": 0, "used": {-direction * Room.HALF: true}}]
	var plan := {"rooms": entries, "edges": [{"from": 0, "to": 1, "at": Vector2i.ZERO, "direction": direction, "level": 0, "rise": 1}],
		"graph": {0: [1], 1: [0]}, "drops": []}
	var site := _compose(composer, plan)
	if site.has("error"):
		return false
	await _mount(composer.placements)
	var end: Vector3i = site.chambers[1].center
	if not _place(START) or not _walk(end) or not _walk(START):
		return false
	print("DUNGEON_STAIRS_PASSED direction=", direction)
	return true


func _drops() -> bool:
	var composer := Composer.new(ROOT)
	var room := Room.read(composer.asset("prefabs/room-floor.json"),
		{"units": [[0, 0], [1, 0], [2, 0]], "doors": [[0, 0, "west"]]})
	if room.has("error"):
		return false
	var entries: Array[Dictionary] = [
		{"room": room, "origin": Vector2i.ZERO, "level": 0, "turns": 0, "used": {}},
		{"room": room, "origin": Vector2i.ZERO, "level": 4, "turns": 0, "used": {}},
		{"room": room, "origin": Vector2i(0, 4), "level": 0, "turns": 0, "used": {}}]
	var occupied: Dictionary = {}
	for i in range(entries.size()):
		var entry := entries[i]
		for tile: Vector2i in room.footprint:
			var p: Vector2i = entry.origin + tile
			occupied[Vector3i(p.x, entry.level, p.y)] = i
	occupied[Vector3i(2, 2, 0)] = Dungeon.PASSAGE
	# A blocked rim or landing must reject every proposed connection,
	# independently of the clear intervening vertical volume.
	var rejected: Array[Dictionary] = entries.duplicate(true)
	rejected[1].room.clear_rim = false
	if not Drop.find_all(rejected, occupied).is_empty():
		return false
	rejected = entries.duplicate(true)
	rejected[0].room.clear_landing = false
	if not Drop.find_all(rejected, occupied).is_empty():
		return false
	var drops := Drop.find_all(entries, occupied)
	if drops.size() != 2:
		return false
	for drop in drops:
		if drop.from != 1 or drop.targets != [0] or drop.top.y - drop.bottom.y != 4 or drop.top.x == 2:
			return false
		entries[1].get_or_add("openings", {})[drop.tile] = true
	var site := _compose(composer, {"rooms": entries, "edges": [], "graph": {0: [], 1: [0], 2: []}, "drops": drops})
	if site.has("error"):
		return false
	# Match the obstructing reserved unit with actual passage geometry.
	composer.placements.append({"origin": START + Vector3i(14, 14, 0), "prefab": Passage.tile([Vector3i.LEFT, Vector3i.RIGHT]), "in_void": true})
	await _mount(composer.placements)
	for drop in site.drops + site.get("internal_drops", []):
		var top: Vector3i = drop.top
		var bottom: Vector3i = drop.bottom
		var rim := top + Vector3i.BACK * 2
		if not _place(rim):
			print("SHAFT_RIM_FAILED ", rim)
			return false
		var center := Vector2(top.x + 0.5, top.z + 0.5)
		var falling := false
		var lowest := _motion.position.y
		for i in range(200):
			var offset := center - Vector2(_motion.position.x, _motion.position.z)
			_motion.step(offset.limit_length(Motion.SPEED * DELTA) / (Motion.SPEED * DELTA), false, DELTA)
			falling = falling or _motion.vertical < -1.0
			lowest = minf(lowest, _motion.position.y)
			if _motion.grounded and absf(_motion.position.y - bottom.y) < 0.05:
				break
		if not falling or not _motion.grounded or absf(lowest - bottom.y) > 0.05 or Vector2(_motion.position.x, _motion.position.z).distance_to(center) > 0.3:
			print("SHAFT_LANDING_FAILED ", drop, " actual=", _motion.position)
			return false
		if not _walk(bottom + Vector3i.BACK * 2):
			return false
		print("DUNGEON_SHAFT_PASSED top=", top, " bottom=", bottom)
	# The obstructed third column must keep its intact upper floor.
	if not _place(START + Vector3i(14, 28, 0)):
		return false
	for i in range(20):
		_motion.step(Vector2.ZERO, false, DELTA)
	return _motion.grounded and absf(_motion.position.y - START.y - 28.0) < 0.05


func _authored_volume() -> bool:
	var composer := Composer.new(ROOT)
	var room := Room.load_definition(ROOT, {"version": 2, "id": "test-volume", "unit": "prefabs/room-floor.json",
		"occupied_cells": [[0, 0, 0], [0, 1, 0], [1, 1, 0]], "openings": [[1, 1, 0, "east"], [0, 0, 0, "south"], [1, 1, 0, "up"]]})
	if room.has("error"):
		return false
	for turns in range(4):
		composer.placements.clear()
		var entry := {"room": room, "origin": Vector2i.ZERO, "level": 0, "turns": turns, "used": {}}
		var site := _compose(composer, {"rooms": [entry], "edges": [], "graph": {0: []}, "drops": []})
		if site.has("error"):
			return false
		await _mount(composer.placements)
		var upper := START + Vector3i.UP * 7
		var side := Room.Prefab.rotate(Vector3i.RIGHT, turns)
		var approach := upper + side * 7
		var rim := upper + side * 2
		if not _place(approach) or not _walk(rim):
			return false
		# The unused horizontal socket and unused upward socket are solid.
		if _cell(approach + side * 3) == 0 or _cell(approach + Vector3i.UP * 5) == 0:
			return false
		var center := Vector2(upper.x + 0.5, upper.z + 0.5)
		for tick in range(200):
			var offset := center - Vector2(_motion.position.x, _motion.position.z)
			_motion.step(offset.limit_length(Motion.SPEED * DELTA) / (Motion.SPEED * DELTA), false, DELTA)
			if _motion.grounded and absf(_motion.position.y - START.y) < 0.05:
				break
		if not _motion.grounded or absf(_motion.position.y - START.y) > 0.05:
			return false
	print("DUNGEON_AUTHORED_VOLUME_PASSED")
	return true


func _detour_corridor() -> bool:
	var composer := Composer.new(ROOT)
	var room := Room.read(composer.asset("prefabs/room-hall.json"))
	var dungeon := Dungeon.new()
	dungeon._occupied[Vector3i.ZERO] = Dungeon.PASSAGE
	dungeon._occupied[Vector3i(2, 0, 0)] = Dungeon.PASSAGE
	dungeon._frontier.append({"at": Vector2i.ZERO, "direction": Vector2i.RIGHT, "owner": -1, "level": 0})
	if not dungeon._choose(room, true, 0).is_empty():
		return false
	var best := dungeon._detour(room, true, 0)
	if best.is_empty() or best.link.get("prefix", []).is_empty():
		return false
	dungeon._add(best, true)
	var plan := {"rooms": dungeon._rooms, "edges": dungeon._edges, "graph": dungeon._graph, "drops": []}
	var site := _compose(composer, plan)
	if site.has("error"):
		return false
	composer.placements.append({"origin": START, "turns": 3, "prefab": composer.asset("prefabs/dungeon-gate.json")})
	await _mount(composer.placements)
	var link: Dictionary = dungeon._edges[0]
	if not _place(START + Vector3i.RIGHT * 2):
		return false
	for tile: Vector2i in link.prefix:
		if not _walk(START + Vector3i(tile.x, 0, tile.y) * Room.SIDE):
			return false
	var tile: Vector2i = link.at + link.direction
	if not _walk(START + Vector3i(tile.x, 0, tile.y) * Room.SIDE) or not _walk(site.chambers[0].center):
		return false
	print("DUNGEON_DETOUR_CORRIDOR_PASSED")
	return true


func _cell(point: Vector3i) -> int:
	var coordinate := Chunk.coordinate(Vector3(point))
	if not _store.chunks.has(coordinate):
		return 0
	return Chunk.cell(_store.chunks[coordinate]["bytes"], point - coordinate * Chunk.SIDE)


func _walkable(point: Vector3i) -> bool:
	return _cell(point + Vector3i.DOWN) != 0 and _cell(point) == 0 and _cell(point + Vector3i.UP) == 0


# Find a directed route in the stamped voxels, then physically replay it.
# Downward shafts are one-way edges; ordinary floor transitions may go
# either direction. A successful graph search alone never passes the test.
func _routes(start: Vector3i, site: Dictionary) -> Dictionary:
	var falls: Dictionary = {}
	for drop in site.drops + site.get("internal_drops", []):
		for direction: Vector2i in DIRECTIONS:
			falls[drop.top + Vector3i(direction.x, 0, direction.y) * 2] = drop.bottom
	var queue: Array[Vector3i] = [start]
	var previous: Dictionary = {start: start}
	var cursor := 0
	while cursor < queue.size():
		var p := queue[cursor]
		cursor += 1
		var neighbors: Array[Vector3i] = []
		if falls.has(p):
			neighbors.append(falls[p])
		for direction: Vector2i in DIRECTIONS:
			for dy: int in [0, 1, -1]:
				var next := p + Vector3i(direction.x, dy, direction.y)
				if _walkable(next):
					neighbors.append(next)
					break
		for next in neighbors:
			if not previous.has(next):
				previous[next] = p
				queue.append(next)
	return previous


func _generated(reference: String, seed: String, content_root: String = ROOT, append_reference: bool = true) -> bool:
	var composer := Composer.new(content_root)
	var kit := composer.dungeon(reference)
	if kit.has("error"):
		return false
	var plan := Dungeon.new().plan(kit, seed + ":" + reference if append_reference else seed)
	if plan.has("error"):
		print(plan)
		return false
	var site := _compose(composer, plan)
	if site.has("error") or site.chambers.size() != kit.count:
		return false
	var gate := composer.asset("prefabs/dungeon-gate.json")
	composer.placements.append({"origin": START, "turns": 3, "prefab": Sites.interior_gate(gate)})
	await _mount(composer.placements)
	var start := START + Vector3i.RIGHT * 2
	var routes := _routes(start, site)
	var targets: Array[Vector3i] = []
	for chamber in site.chambers:
		if chamber.has("unit_accesses"):
			targets.append_array(chamber.unit_accesses)
		targets.append(chamber.access)
	for target in targets:
		if not routes.has(target):
			print("MISSING_ROUTE ", target)
			return false
		var path: Array[Vector3i] = [target]
		while path.back() != start:
			path.append(routes[path.back()])
		path.reverse()
		if not _place(start):
			return false
		for i in range(1, path.size()):
			if not _walk(path[i]):
				print("CHAMBER_FAILED ", target)
				return false
		if not _motion.grounded or _motion.position.distance_to(Vector3(target) + CENTER) > 0.05:
			return false
	# The final objective is not interchangeable with another room marker.
	if _motion.position.distance_to(site.objective) > 0.05:
		return false
	print("DUNGEON_ROOMS_PASSED ", reference, " seed=", seed, " rooms=", site.chambers.size())
	return true


func _fail(reason: String) -> void:
	push_error("Dungeon motion: " + reason)
	_motion.close()
	_store.shutdown()
	quit(1)
