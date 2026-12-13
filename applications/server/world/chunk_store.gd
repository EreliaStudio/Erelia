extends RefCounted

const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

var terrain := Terrain.new()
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
	for coordinate in pending.keys():
		var entry: Dictionary = pending[coordinate]
		if not WorkerThreadPool.is_task_completed(entry["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(entry["task"])
		pending.erase(coordinate)
		if wanted.has(coordinate) and entry["result"][0].size() == Chunk.BYTE_COUNT:
			chunks[coordinate] = {"bytes": entry["result"][0], "wire": entry["result"][1]}
		elif wanted.has(coordinate):
			_retry_at[coordinate] = Time.get_ticks_msec() + 1000
			push_warning("Chunk generation failed: " + str(coordinate))
	for coordinate in _retry_at.keys():
		if not wanted.has(coordinate):
			_retry_at.erase(coordinate)
	for coordinate in chunks.keys():
		if not wanted.has(coordinate):
			chunks.erase(coordinate)


func shutdown() -> void:
	for entry in pending.values():
		WorkerThreadPool.wait_for_task_completion(entry["task"])
	pending.clear()
	chunks.clear()
	_retry_at.clear()


func known(point: Vector3i) -> bool:
	if point.x < 0 or point.z < 0 or point.x >= terrain.dimensions.x or point.z >= terrain.dimensions.z or point.y < 0 or point.y >= terrain.dimensions.y:
		return true
	return chunks.has(Chunk.coordinate(Vector3(point)))


func solid(point: Vector3i) -> bool:
	if point.x < 0 or point.z < 0 or point.x >= terrain.dimensions.x or point.z >= terrain.dimensions.z or point.y < 0:
		return true
	if point.y >= terrain.dimensions.y:
		return false
	var coordinate := Chunk.coordinate(Vector3(point))
	if not chunks.has(coordinate):
		return true
	return Chunk.cell(chunks[coordinate]["bytes"], point - coordinate * Chunk.SIDE) != 0
