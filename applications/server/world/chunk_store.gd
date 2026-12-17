extends RefCounted

const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const CityState = preload("res://applications/server/world/city_state.gd")
const CityOverlay = preload("res://applications/server/world/city_overlay.gd")

const Geometry = preload("res://shared/voxel/collision_geometry.gd")

var terrain := Terrain.new()
var _resident: Dictionary = {}
var geometry: Geometry
var physics := World3D.new()
var chunks: Dictionary = {}
var pending: Dictionary = {}
var _retry_at: Dictionary = {}
# Raw chunks can be present before their collision geometry is published.
# Dirty revisions invalidate any worker result whose neighbor data changed.
var _dirty: Dictionary = {}
var _revision := 0
var _nav_serial := 0
var _mesher: Geometry
var _mesh_task := -1
var _mesh_output: Array[Dictionary] = []
const MESH_BATCH := 6
const MAX_UNLOAD_PER_COLLECT := 64
const Roads = preload("res://shared/voxel/road_network.gd")
var completed: Dictionary = {}
var exit_open := false
var _task := -1
var _next: CityOverlay
var _next_spawn: Dictionary = {}
var spawn_data: Dictionary = {}
const SPAWN_CACHE_RADIUS := 12
var _progress: Dictionary = {}
var city: CityOverlay
var city_state: Dictionary = {}


func can_request(coordinate: Vector3i) -> bool:
	return not chunks.has(coordinate) and not pending.has(coordinate) and Time.get_ticks_msec() >= int(_retry_at.get(coordinate, 0))


func request(coordinate: Vector3i) -> void:
	_retry_at.erase(coordinate)
	var result: Array = [PackedByteArray(), "", false]
	var patch: Dictionary = city.patches.get(coordinate, {}) if city != null else {}
	var task := WorkerThreadPool.add_task(func() -> void:
		var bytes := CityOverlay.apply(terrain.generate(coordinate, Callable(), patch.get("reserved", {})), coordinate, patch)
		result[0] = bytes
		if bytes.size() == Chunk.BYTE_COUNT:
			result[1] = Chunk.wire(bytes)
			result[2] = Chunk.is_empty(bytes), true, "Streamed terrain")
	pending[coordinate] = {"task": task, "result": result, "patch": patch}


# The stream replaces its frozen union on every interest change. A mutable
# dictionary supplied by another caller must always be checked afresh.
func has_all(wanted: Dictionary) -> bool:
	return is_same(wanted, _resident) and chunks.size() == wanted.size()


func collect(wanted: Dictionary, deadline: int = 0) -> void:
	if deadline == 0:
		deadline = Time.get_ticks_usec() + 3500
	if pending.is_empty() and has_all(wanted):
		_collect_meshes(wanted, deadline)
		return
	for coordinate in pending.keys():
		if Time.get_ticks_usec() >= deadline:
			return
		var entry: Dictionary = pending[coordinate]
		if not WorkerThreadPool.is_task_completed(entry["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(entry["task"])
		pending.erase(coordinate)
		var patch: Dictionary = city.patches.get(coordinate, {}) if city != null else {}
		if entry["patch"] != patch:
			continue
		if wanted.has(coordinate) and entry["result"][0].size() == Chunk.BYTE_COUNT:
			if entry["result"][2]:
				# Missing and empty neighbor data are geometrically identical.
				# Empty sky/void needs neither a collision job nor seam rebuild.
				_publish(coordinate, entry["result"][0], entry["result"][1], PackedVector3Array())
			else:
				chunks[coordinate] = {"bytes": entry["result"][0], "wire": entry["result"][1], "body": RID(), "shape": null, "empty": false}
				_mark(coordinate)
		elif wanted.has(coordinate):
			_retry_at[coordinate] = Time.get_ticks_msec() + 1000
			push_warning("Chunk generation failed: " + str(coordinate))
	for coordinate in _retry_at.keys():
		if not wanted.has(coordinate):
			_retry_at.erase(coordinate)
	# Once there are no outsiders, all later arrivals are checked against
	# this exact union above. Avoid rescanning hundreds of resident chunks
	# on every partially filled pass. Removals invalidate the proof.
	if not is_same(_resident, wanted):
		var unloaded := 0
		var complete := true
		for coordinate in chunks.keys():
			if Time.get_ticks_usec() >= deadline:
				complete = false
				break
			if not wanted.has(coordinate):
				_unload(coordinate)
				unloaded += 1
				if unloaded >= MAX_UNLOAD_PER_COLLECT:
					complete = false
					break
		if complete and wanted.is_read_only():
			_resident = wanted
	if Time.get_ticks_usec() < deadline:
		_collect_meshes(wanted, deadline)


func replace_city(next: CityOverlay, state: Dictionary, prepared_spawn: Dictionary = {}) -> Dictionary:
	# Only resident/retrying chunks need invalidation. The full overlay may
	# contain thousands of patches; generation already checks its submitted
	# patch against the current overlay before accepting a completed task.
	var changed: Dictionary = {}
	var previous: Dictionary = city.patches if city != null else {}
	for coordinate in chunks.keys():
		if previous.get(coordinate, {}) != next.patches.get(coordinate, {}):
			changed[coordinate] = true
			_unload(coordinate)
	for coordinate in _retry_at.keys():
		if previous.get(coordinate, {}) != next.patches.get(coordinate, {}):
			_retry_at.erase(coordinate)
	city = next
	spawn_data = prepared_spawn
	city_state = CityState.snapshot(state)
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
			var changed := replace_city(_next, state, _next_spawn)
			_next = null
			_next_spawn = {}
			_progress.clear()
			return {"changed": changed}
		_next = null
		_next_spawn = {}
		_progress.clear()
	if (is_same(state, city_state) or state == city_state) and events == completed and world.exit_open == exit_open:
		return {}
	_progress = {"state": CityState.snapshot(state), "events": events.duplicate(), "open": world.exit_open}
	_next = CityOverlay.new()
	_task = WorkerThreadPool.add_task(func() -> void:
		if not content.is_empty():
			_next.compose(terrain, content, _progress["state"], true, true)
		else:
			_next.spawn = terrain.spawn()
		Roads.new().build(terrain, _next, _progress["events"], _progress["open"])
		_next_spawn = prepare_spawn(terrain, _next))
	return {}


# Spawn searches are the only live-server callers that need procedural
# surface heights. A single column_sampler builds the expensive natural
# passage plans on the layout worker. The bounded snapshot covers every
# deterministic roster offset for up to twenty players and the nominal fallback radius.
static func prepare_spawn(source: Terrain, overlay: CityOverlay) -> Dictionary:
	var at := overlay.spawn if overlay != null else source.spawn()
	var heights: Dictionary = {}
	var sampler := source.column_sampler()
	for z in range(floori(at.z) - SPAWN_CACHE_RADIUS, floori(at.z) + SPAWN_CACHE_RADIUS + 1):
		for x in range(floori(at.x) - SPAWN_CACHE_RADIUS, floori(at.x) + SPAWN_CACHE_RADIUS + 1):
			var natural := 0
			if x >= 0 and z >= 0 and x < source.dimensions.x and z < source.dimensions.z:
				natural = int(sampler.call(x, z)["height"])
			heights[Vector2i(x, z)] = overlay.surface_at(x, z, natural) if overlay != null else natural
	return {"position": at, "heights": heights}


func spawn() -> Vector3:
	if not spawn_data.is_empty():
		return spawn_data["position"]
	return city.spawn if city != null else terrain.spawn()


func surface_at(x: int, z: int) -> int:
	if not spawn_data.is_empty():
		var point := Vector2i(x, z)
		if spawn_data["heights"].has(point):
			return int(spawn_data["heights"][point])
	var natural := terrain.surface_at(x, z)
	return city.surface_at(x, z, natural) if city != null else natural


func idle() -> bool:
	return chunks.is_empty() and pending.is_empty() and _task < 0 and _mesh_task < 0 and _mesh_output.is_empty()


# Only called after all jobs and physics bodies have drained.
func detach_layout() -> Array:
	assert(idle())
	var data := [terrain, city, city_state, spawn_data]
	terrain = null
	city = null
	city_state = {}
	spawn_data = {}
	return data


func shutdown() -> void:
	if _mesh_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_mesh_task)
		_mesh_task = -1
	_mesh_output.clear()
	_dirty.clear()
	_mesher = null
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	for entry in pending.values():
		WorkerThreadPool.wait_for_task_completion(entry["task"])
	pending.clear()
	_resident = {}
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
	_nav_serial += 1
	chunks[coordinate] = {"bytes": bytes, "wire": wire, "body": body, "shape": shape, "empty": Chunk.is_empty(bytes), "nav_stamp": _nav_serial}


func _unload(coordinate: Vector3i) -> void:
	if not chunks[coordinate]["empty"]:
		_mark(coordinate)
	_remove(coordinate)


func _remove(coordinate: Vector3i) -> void:
	_resident = {}
	var body: RID = chunks[coordinate]["body"]
	if body.is_valid():
		PhysicsServer3D.free_rid(body)
	chunks.erase(coordinate)
	_dirty.erase(coordinate)


# Unloaded in-world space is never treated as air. Outside the finite
# dimensions is real empty space, so a player may walk off the world.
func region_known(at: Vector3) -> bool:
	var low := Chunk.coordinate(at - Vector3(0.9, 1.5, 0.9))
	var high := Chunk.coordinate(at + Vector3(0.9, 3.1, 0.9))
	var limit := Chunk.coordinate(Vector3(terrain.extent() - Vector3i.ONE))
	for y in range(maxi(0, low.y), mini(limit.y, high.y) + 1):
		for z in range(maxi(0, low.z), mini(limit.z, high.z) + 1):
			for x in range(maxi(0, low.x), mini(limit.x, high.x) + 1):
				if not is_ready(Vector3i(x, y, z)):
					return false
	return true


func dirty_count() -> int:
	return _dirty.size()


func is_ready(coordinate: Vector3i) -> bool:
	return chunks.has(coordinate) and not _dirty.has(coordinate)


# A stamp is assigned on every collision publication (including empty chunks).
# Unloaded/dirty geometry is never considered a valid navigation input.
func nav_stamp(coordinate: Vector3i) -> int:
	if not is_ready(coordinate):
		return -1
	return int(chunks[coordinate].get("nav_stamp", -1))


func nav_faces(coordinate: Vector3i) -> PackedVector3Array:
	if not is_ready(coordinate):
		return PackedVector3Array()
	var shape: ConcavePolygonShape3D = chunks[coordinate]["shape"]
	return shape.get_faces() if shape != null else PackedVector3Array()


func _mark(coordinate: Vector3i) -> void:
	_revision += 1
	var bytes: PackedByteArray = chunks[coordinate]["bytes"]
	_dirty[coordinate] = _revision
	for side in Geometry.DIRECTIONS:
		var neighbor: Vector3i = coordinate + side
		if chunks.has(neighbor) and not chunks[neighbor]["empty"] and Chunk.touches(bytes, chunks[neighbor]["bytes"], side):
			_dirty[neighbor] = _revision


# Geometry collection (including polygon clipping) runs outside the physics
# thread. Only immutable voxel data and private cache state reach the worker.
# Collision resources/RIDs are published on the owning thread, and stale
# results are discarded if an overlay, neighbor or interest changed.
func _collect_meshes(wanted: Dictionary, service_deadline: int) -> void:
	if _mesh_task >= 0:
		if not WorkerThreadPool.is_task_completed(_mesh_task):
			return
		WorkerThreadPool.wait_for_task_completion(_mesh_task)
		_mesh_task = -1
	var deadline := mini(service_deadline, Time.get_ticks_usec() + 1800)
	while not _mesh_output.is_empty():
		if Time.get_ticks_usec() >= deadline:
			return
		var entry: Dictionary = _mesh_output.pop_front()
		var coordinate: Vector3i = entry["coordinate"]
		if _dirty.get(coordinate, -1) != entry["revision"] or not wanted.has(coordinate):
			continue
		var chunk: Dictionary = chunks[coordinate]
		var body: RID = chunk["body"]
		if body.is_valid():
			PhysicsServer3D.free_rid(body)
		_publish(coordinate, chunk["bytes"], chunk["wire"], entry["faces"])
		_dirty.erase(coordinate)
	if Time.get_ticks_usec() >= deadline:
		return
	if wanted.is_empty():
		# No worker is running here and all completed output was drained.
		# Release the private geometry cache even during gradual chunk eviction.
		_mesher = null
		return
	if _dirty.is_empty():
		return
	if _mesher == null:
		_mesher = geometry.fork()
	# Bucket only the dirty subset. Priorities are small Manhattan distances.
	var by_distance := {}
	for coordinate in _dirty:
		if not wanted.has(coordinate):
			continue
		var distance := int(wanted[coordinate])
		if not by_distance.has(distance):
			by_distance[distance] = []
		by_distance[distance].append(coordinate)
	var distances := by_distance.keys()
	distances.sort()
	var coordinates := []
	for distance in distances:
		coordinates.append_array(by_distance[distance])
		if coordinates.size() >= MESH_BATCH:
			break
	var jobs: Array[Dictionary] = []
	for coordinate: Vector3i in coordinates:
		var neighbors: Dictionary = {}
		for side in Geometry.DIRECTIONS:
			if chunks.has(coordinate + side):
				neighbors[side] = chunks[coordinate + side]["bytes"]
		jobs.append({"coordinate": coordinate, "revision": _dirty[coordinate],
			"bytes": chunks[coordinate]["bytes"], "neighbors": neighbors})
		if jobs.size() >= MESH_BATCH:
			break
	if jobs.is_empty():
		return
	var output: Array[Dictionary] = []
	_mesh_output = output
	_mesh_task = WorkerThreadPool.add_task(func() -> void:
		for job in jobs:
			output.append({"coordinate": job["coordinate"], "revision": job["revision"],
				"faces": _mesher.faces(job["bytes"], job["neighbors"])}), true, "Streamed collisions")
