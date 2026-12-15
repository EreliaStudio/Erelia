extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://applications/server/world/character_motion.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Portal = preload("res://shared/voxel/portal_layout.gd")
const Table = preload("res://shared/voxel/portal_table.gd")
const Driver = preload("res://tests/portal_driver.gd")

const ORIGIN := Vector3i(8, 1, 8)
const DELTA := 0.05
const HERO_OFFSET := Vector3.UP * 0.8

var _geometry := Geometry.new()
var _codes: Dictionary
var _store := Store.new()
var _motion := Motion.new()
var _table := Table.new()
var _entries := 0
var _destination := Vector3(40.5, 1, 40.5)
var _context := ""
var _valid_link := true


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var catalog := Chunk.catalog("res://content")
	if catalog.has("error"):
		_fail(str(catalog["error"]))
		return
	_codes = catalog["codes"]
	var error := _geometry.configure("res://content", catalog["references"])
	if not error.is_empty():
		_fail(error)
		return
	_store.geometry = _geometry
	_store.terrain.dimensions = Vector3i.ONE * Chunk.SIDE
	_store.terrain.flat = true
	var tested := 0
	for reference: String in [Portal.DEFAULT_PREFAB, "prefabs/world-portal-grass.json", "prefabs/world-portal-wood.json"]:
		var loaded := Prefab.load_file("res://content", reference)
		if loaded.has("error"):
			_fail(str(loaded["error"]))
			return
		for turns in range(4):
			_context = "%s rotation=%d" % [reference, turns]
			if not await _exercise(loaded["data"], turns):
				return
			tested += 1
			print("PORTAL_MOTION_CASE_PASSED ", _context)
	print("PORTAL_MOTION_TEST_PASSED cases=", tested)
	quit()


func _exercise(prefab: Dictionary, turns: int) -> bool:
	# Production voxel stamping, collision builder, character controller and
	# portal table. Only the flat terrain and the initial spawn are fixtures.
	var bytes := Chunk.empty()
	for x in range(Chunk.SIDE):
		for z in range(Chunk.SIDE):
			bytes.encode_u16(Chunk.index(Vector3i(x, 0, z)) * 2, int(_codes["voxels/grass-block.json"]))
	var placements: Array[Dictionary] = [{"origin": ORIGIN, "turns": turns}]
	var patches := Portal.patches(placements, prefab, _codes)
	if patches.size() != 1 or not patches.has(Vector3i.ZERO):
		return _fail("fixture must fit in one chunk")
	bytes = Portal.apply(bytes, patches[Vector3i.ZERO])
	var cells: Array[Vector3i] = []
	for cell in Prefab.placement(prefab, ORIGIN, turns):
		if cell["voxel"] == Portal.PORTAL_VOXEL:
			cells.append(Prefab.coordinate(cell["position"]))
	_table = Table.new()
	if _table.register("forward", cells, "world-2", _destination) != OK:
		return _fail("register rotated trigger")
	_entries = 0
	_valid_link = true
	_store._publish(Vector3i.ZERO, bytes, Chunk.wire(bytes), _geometry.faces(bytes))
	_motion.attach(_store.physics.space)
	await physics_frame
	await physics_frame

	var entry := Vector3(ORIGIN) + Vector3(0.5, 0, 0.5)
	var local := Prefab.coordinate(prefab["markers"]["arrival"]) - Prefab.coordinate(prefab["anchor"])
	var arrival := entry + Vector3(Prefab.rotate(local, turns))
	var normal := Driver.horizontal_normal(entry, arrival)
	var axis := Vector3(normal.x, 0, normal.y)
	var rear := entry + (entry - arrival)
	if Driver.retreat_point(entry, arrival, entry + axis) != rear:
		return _fail("incorrect rear retreat target")
	var tangent := Vector3(-axis.z, 0, axis.x)
	var center := Vector2(entry.x, entry.z)
	var obstacles: Array[Rect2] = [Driver.exclusion(center, normal)]
	var route := Driver.route(Vector2(rear.x, rear.z), Vector2(arrival.x, arrival.z), Rect2(0.5, 0.5, 15, 15), obstacles)
	if route.size() < 3 or not _place(rear):
		return _fail("rear spawn or obstacle-avoiding route")
	for i in range(1, route.size()):
		if not await _walk(Vector3(route[i].x, arrival.y, route[i].y)):
			return _fail("walk around frame, waypoint %d" % i)
	if _entries != 0 or not _outside_at(arrival):
		return _fail("unintended activation or incorrect arrival after detour")

	# Enter, remain in the trigger, back out after a rejected transfer, then
	# enter again. No teleport is simulated here; the table observes motion.
	if not await _enter(entry) or _entries != 1 or not _inside():
		return _fail("first physical entry")
	var stopped := _motion.position
	for i in range(8):
		await physics_frame
		_step(Vector2.ZERO)
		if _entries != 1 or not _inside() or _motion.position.distance_to(stopped) > 0.1:
			return _fail("standing inside moved or retriggered portal")
	if not await _walk(Driver.retreat_point(entry, arrival, _motion.position)) or _entries != 1 or not _outside_at(arrival):
		return _fail("retreat did not return to the front arrival")
	if not await _walk(entry) or _entries != 2 or not _inside():
		return _fail("repeated physical entry")
	if not await _walk(rear) or _entries != 2 or not _outside_at(rear):
		return _fail("leaving through rear failed or retriggered portal")
	if not await _enter(entry) or _entries != 3 or not _inside():
		return _fail("physical entry from rear")
	if not await _walk(Driver.retreat_point(entry, arrival, _motion.position)) or _entries != 3 or not _outside_at(rear):
		return _fail("rear retreat did not return to the rear arrival")

	# The opening is passable, but its side pillars must remain collidable.
	for side: int in [-1, 1]:
		var pillar_offset := tangent * float(side) * 2.0
		if not _place(arrival + pillar_offset):
			return _fail("pillar approach spawn")
		for i in range(20):
			await physics_frame
			_step(normal)
		if (_motion.position - entry).dot(axis) >= -0.5 or _entries != 3:
			return _fail("pillar collision or false trigger, side=%d" % side)
	if not _valid_link:
		return _fail("wrong destination or arrival")
	_motion.close()
	_store.shutdown()
	return true


func _place(target: Vector3) -> bool:
	return _motion.place(target + Vector3.UP * 0.05) and _table.at(_motion.position + HERO_OFFSET).is_empty()


func _inside() -> bool:
	return _motion.grounded and _table.at(_motion.position + HERO_OFFSET) == "forward"


func _outside_at(expected: Vector3) -> bool:
	return _motion.grounded and _motion.position.distance_to(expected) < 0.15 and _table.at(_motion.position + HERO_OFFSET).is_empty()


# Stop on the first sampled entry, as the network driver does on a refusal.
func _enter(target: Vector3) -> bool:
	var previous_count := _entries
	for i in range(160):
		var offset := target - _motion.position
		var horizontal := Vector2(offset.x, offset.z)
		if horizontal.length() < 0.08:
			return false
		await physics_frame
		_step(horizontal.limit_length(Motion.SPEED * DELTA) / (Motion.SPEED * DELTA))
		if _entries != previous_count:
			return _entries == previous_count + 1 and _motion.grounded
	return false


func _walk(target: Vector3) -> bool:
	for i in range(160):
		var offset := target - _motion.position
		var horizontal := Vector2(offset.x, offset.z)
		if horizontal.length() < 0.08:
			return _motion.grounded and absf(offset.y) < 0.12
		await physics_frame
		_step(horizontal.limit_length(Motion.SPEED * DELTA) / (Motion.SPEED * DELTA))
	return false


func _step(direction: Vector2) -> void:
	var previous := _motion.position
	_motion.step(direction, false, DELTA)
	var link := _table.entry(previous + HERO_OFFSET, _motion.position + HERO_OFFSET)
	if not link.is_empty():
		_entries += 1
		_valid_link = _valid_link and link.get("world_id") == "world-2" and link.get("position") == _destination


func _fail(reason: String) -> bool:
	push_error("Portal motion: %s: %s (position=%s entries=%d)" % [_context, reason, _motion.position, _entries])
	_motion.close()
	_store.shutdown()
	quit(1)
	return false
