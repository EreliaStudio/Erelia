extends RefCounted

const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const CityOverlay = preload("res://applications/server/world/city_overlay.gd")

const Geometry = preload("res://shared/voxel/collision_geometry.gd")

var terrain := Terrain.new()
var geometry: Geometry
var physics := World3D.new()
var chunks: Dictionary = {}
var pending: Dictionary = {}
var _retry_at: Dictionary = {}
const Roads = preload("res://shared/voxel/road_network.gd")
var completed: Dictionary = {}
var exit_open := false
var _task := -1
var _next: CityOverlay
var _progress: Dictionary = {}
var city: CityOverlay
var city_state: Dictionary = {}


func can_request(coordinate: Vector3i) -> bool:
	return not chunks.has(coordinate) and not pending.has(coordinate) and Time.get_ticks_msec() >= int(_retry_at.get(coordinate, 0))


func request(coordinate: Vector3i) -> void:
	_retry_at.erase(coordinate)
	var result: Array = [PackedByteArray(), ""]
	var patch: Dictionary = city.patches.get(coordinate, {}) if city != null else {}
	var task := WorkerThreadPool.add_task(func() -> void:
		var bytes := CityOverlay.apply(terrain.generate(coordinate, Callable(), patch.get("reserved", {})), coordinate, patch)
		result[0] = bytes
		if bytes.size() == Chunk.BYTE_COUNT:
			result[1] = Chunk.wire(bytes))
	pending[coordinate] = {"task": task, "result": result, "patch": patch}


func collect(wanted: Dictionary) -> void:
	var dirty: Dictionary = {}
	for coordinate in pending.keys():
		var entry: Dictionary = pending[coordinate]
		if not WorkerThreadPool.is_task_completed(entry["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(entry["task"])
		pending.erase(coordinate)
		var patch: Dictionary = city.patches.get(coordinate, {}) if city != null else {}
		if entry["patch"] != patch:
			continue
		if wanted.has(coordinate) and entry["result"][0].size() == Chunk.BYTE_COUNT:
			chunks[coordinate] = {"bytes": entry["result"][0], "wire": entry["result"][1], "body": RID(), "shape": null}
			_mark(dirty, coordinate)
		elif wanted.has(coordinate):
			_retry_at[coordinate] = Time.get_ticks_msec() + 1000
			push_warning("Chunk generation failed: " + str(coordinate))
	for coordinate in _retry_at.keys():
		if not wanted.has(coordinate):
			_retry_at.erase(coordinate)
	for coordinate in chunks.keys():
		if not wanted.has(coordinate):
			_remove(coordinate)
			_mark(dirty, coordinate)
	for coordinate in dirty:
		if chunks.has(coordinate):
			_rebuild(coordinate)


func replace_city(next: CityOverlay, state: Dictionary) -> Dictionary:
	var dirty: Dictionary = {}
	var changed: Dictionary = {}
	var previous: Dictionary = city.patches if city != null else {}
	for coordinate in previous:
		if previous[coordinate] != next.patches.get(coordinate, {}):
			changed[coordinate] = true
	for coordinate in next.patches:
		if next.patches[coordinate] != previous.get(coordinate, {}):
			changed[coordinate] = true
	city = next
	city_state = state.duplicate(true)
	for coordinate in changed:
		_retry_at.erase(coordinate)
		if chunks.has(coordinate):
			_remove(coordinate)
			_mark(dirty, coordinate)
	for coordinate in dirty:
		if chunks.has(coordinate):
			_rebuild(coordinate)
	return changed


# Build a fresh immutable overlay off the physics thread. Discard stale
# snapshots if another event was committed while the route search ran.
func refresh(world: RefCounted, content: Dictionary) -> Dictionary:
	var state: Dictionary = world.city_state
	var events: Dictionary = world.completed
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return {}
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if _progress["state"] == state and _progress["events"] == events and _progress["open"] == world.exit_open:
			completed = events.duplicate()
			exit_open = world.exit_open
			return {"changed": replace_city(_next, state)}
	if state == city_state and events == completed and world.exit_open == exit_open:
		return {}
	_progress = {"state": state.duplicate(true), "events": events.duplicate(), "open": world.exit_open}
	_next = CityOverlay.new()
	_task = WorkerThreadPool.add_task(func() -> void:
		if not content.is_empty():
			_next.compose(terrain, content, _progress["state"], true, true)
		else:
			_next.spawn = terrain.spawn()
		Roads.new().build(terrain, _next, _progress["events"], _progress["open"]))
	return {}


func spawn() -> Vector3:
	return city.spawn if city != null else terrain.spawn()


func surface_at(x: int, z: int) -> int:
	var natural := terrain.surface_at(x, z)
	return city.surface_at(x, z, natural) if city != null else natural


func shutdown() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	for entry in pending.values():
		WorkerThreadPool.wait_for_task_completion(entry["task"])
	pending.clear()
	for coordinate in chunks.keys():
		_remove(coordinate)
	_retry_at.clear()


func _publish(coordinate: Vector3i, bytes: PackedByteArray, wire: String, faces: PackedVector3Array) -> void:
	var shape: ConcavePolygonShape3D
	var body := RID()
	if not faces.is_empty():
		shape = Geometry.shape(faces)
		body = PhysicsServer3D.body_create()
		PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
		PhysicsServer3D.body_set_collision_layer(body, 1)
		PhysicsServer3D.body_set_collision_mask(body, 0)
		PhysicsServer3D.body_add_shape(body, shape.get_rid())
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(coordinate * Chunk.SIDE)))
		PhysicsServer3D.body_set_space(body, physics.space)
	chunks[coordinate] = {"bytes": bytes, "wire": wire, "body": body, "shape": shape}


func _remove(coordinate: Vector3i) -> void:
	var body: RID = chunks[coordinate]["body"]
	if body.is_valid():
		PhysicsServer3D.free_rid(body)
	chunks.erase(coordinate)


# Unloaded in-world space is never treated as air. Outside the finite
# dimensions is real empty space, so a player may walk off the world.
func region_known(at: Vector3) -> bool:
	var low := Chunk.coordinate(at - Vector3(0.9, 1.5, 0.9))
	var high := Chunk.coordinate(at + Vector3(0.9, 3.1, 0.9))
	var limit := Chunk.coordinate(Vector3(terrain.dimensions - Vector3i.ONE))
	for y in range(maxi(0, low.y), mini(limit.y, high.y) + 1):
		for z in range(maxi(0, low.z), mini(limit.z, high.z) + 1):
			for x in range(maxi(0, low.x), mini(limit.x, high.x) + 1):
				if not chunks.has(Vector3i(x, y, z)):
					return false
	return true


func _mark(dirty: Dictionary, coordinate: Vector3i) -> void:
	dirty[coordinate] = true
	for side in Geometry.DIRECTIONS:
		dirty[coordinate + side] = true


func _rebuild(coordinate: Vector3i) -> void:
	var entry: Dictionary = chunks[coordinate]
	var neighbors: Dictionary = {}
	for side in Geometry.DIRECTIONS:
		if chunks.has(coordinate + side):
			neighbors[side] = chunks[coordinate + side]["bytes"]
	var faces := geometry.faces(entry["bytes"], neighbors)
	_remove(coordinate)
	_publish(coordinate, entry["bytes"], entry["wire"], faces)
