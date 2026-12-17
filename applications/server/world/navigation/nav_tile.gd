extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Candidates = preload("res://shared/navigation/voxel_surface_candidates.gd")
const Probe = preload("res://shared/navigation/surface_probe.gd")
const MAX_NODES := 4096
const MAX_FACE_BYTES := 8 * 1024 * 1024
const OFFSETS := [Vector2i(-1, 0), Vector2i(0, -1), Vector2i(0, 1), Vector2i(1, 0)]
# Cardinal topology is deliberate: no uncertified diagonal shortcuts.

static func key(point: Vector3) -> Vector3i:
	return Vector3i(roundi(point.x * 1000), roundi(point.y * 1000), roundi(point.z * 1000))

# Worker only: immutable, bounded triangle snapshots, no PhysicsServer.
static func extract(coordinate: Vector3i, faces: Dictionary, normal_y: float) -> Dictionary:
	var core := Candidates.extract(faces[coordinate], coordinate, 1.0, normal_y)
	var origin := Vector3(coordinate * Chunk.SIDE)
	var points: Dictionary = {}
	var owned: Dictionary = {}
	for point in core:
		var id := key(point)
		points[id] = point
		owned[id] = true
	for neighbor in faces:
		if neighbor == coordinate:
			continue
		for point in Candidates.extract(faces[neighbor], neighbor, 1.0, normal_y):
			var local := point - origin
			if local.x < -1.01 or local.x > Chunk.SIDE + 1.01 or local.z < -1.01 or local.z > Chunk.SIDE + 1.01 or local.y < -1.41 or local.y > Chunk.SIDE + 1.41:
				continue
			points[key(point)] = point
		if points.size() > MAX_NODES:
			return {"error": "tile_node_cap"}
	if points.size() > MAX_NODES:
		return {"error": "tile_node_cap"}
	return {"points": points, "owned": owned}

# Incremental, owning physics thread. One stand or one directed transition
# per advance call. Caller checks halo stamps before every work batch.
var coordinate: Vector3i
var stamps: Dictionary
var probe: Probe
var points: Dictionary
var owned: Dictionary
var supported: Dictionary = {}
var edges: Dictionary = {}
var columns: Dictionary = {}
var _keys: Array
var _source_keys: Array = []
var _cursor := 0
var _source_cursor := 0
var _targets: Array = []
var _target_cursor := 0
var _walking := false
var finished := false

func _init(at: Vector3i, revision: Dictionary, data: Dictionary, physical_probe: Probe) -> void:
	coordinate = at
	stamps = revision
	points = data.points
	owned = data.owned
	probe = physical_probe
	_keys = points.keys()
	_keys.sort()

func close() -> void:
	if probe != null:
		probe.close()
		probe = null

func advance() -> void:
	if finished:
		return
	if _cursor < _keys.size():
		var id: Vector3i = _keys[_cursor]
		_cursor += 1
		var point: Variant = probe.stand(points[id])
		if point != null:
			supported[id] = point
			var column := Vector2i(floori(point.x), floori(point.z))
			if not columns.has(column):
				columns[column] = []
			columns[column].append(id)
			if owned.has(id):
				_source_keys.append(id)
				edges[id] = []
		return
	if _source_cursor >= _source_keys.size():
		finished = true
		return
	var from: Vector3i = _source_keys[_source_cursor]
	if _targets.is_empty():
		var at: Vector3 = supported[from]
		var col := Vector2i(floori(at.x), floori(at.z))
		for offset in OFFSETS:
			_targets.append_array(columns.get(col + offset, []))
		_targets.sort()
	if _target_cursor < _targets.size():
		var to: Vector3i = _targets[_target_cursor]
		if not _walking:
			_walking = probe.begin_walk(supported[from], supported[to])
			if not _walking:
				_target_cursor += 1
			return
		var state := probe.advance_walk()
		if state != 0:
			if state == 1:
				edges[from].append(to)
			_walking = false
			_target_cursor += 1
		return
	_source_cursor += 1
	_targets.clear()
	_target_cursor = 0

func publish() -> Dictionary:
	assert(finished)
	var nodes: Dictionary = {}
	var count := 0
	for id in _source_keys:
		nodes[id] = supported[id]
		edges[id].make_read_only()
		count += edges[id].size()
	nodes.make_read_only()
	edges.make_read_only()
	stamps.make_read_only()
	# Conservative accounted container allowance, not a process RSS claim.
	return {"coordinate": coordinate, "stamps": stamps, "nodes": nodes, "edges": edges, "bytes": nodes.size() * 256 + count * 64 + stamps.size() * 64 + 512}
