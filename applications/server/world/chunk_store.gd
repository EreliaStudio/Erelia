extends RefCounted

const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

const Geometry = preload("res://shared/voxel/collision_geometry.gd")

var terrain := Terrain.new()
var geometry: Geometry
var physics := World3D.new()
var chunks: Dictionary = {}
var pending: Dictionary = {}
var _retry_at: Dictionary = {}


func can_request(coordinate: Vector3i) -> bool:
	return not chunks.has(coordinate) and not pending.has(coordinate) and Time.get_ticks_msec() >= int(_retry_at.get(coordinate, 0))


func request(coordinate: Vector3i) -> void:
	_retry_at.erase(coordinate)
	var result: Array = [PackedByteArray(), ""]
	var task := WorkerThreadPool.add_task(func() -> void:
		var bytes := terrain.generate(coordinate)
		result[0] = bytes
		if bytes.size() == Chunk.BYTE_COUNT:
			result[1] = Chunk.wire(bytes))
	pending[coordinate] = {"task": task, "result": result}


func collect(wanted: Dictionary) -> void:
	var dirty: Dictionary = {}
	for coordinate in pending.keys():
		var entry: Dictionary = pending[coordinate]
		if not WorkerThreadPool.is_task_completed(entry["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(entry["task"])
		pending.erase(coordinate)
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


func shutdown() -> void:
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
