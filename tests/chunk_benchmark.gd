extends SceneTree

# Run unchanged on both revisions. Only prepare() / faces() are timed.
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const RUNS := 25

var renderer := Renderer.new()


func _initialize() -> void:
	var catalog := Chunk.catalog("res://content")
	renderer.root = "res://content"
	renderer.references = catalog["references"]
	var error := renderer.configure()
	if not error.is_empty():
		push_error(error)
		quit(1)
		return
	var codes: Dictionary = catalog["codes"]
	var solid := Chunk.empty()
	var flat := Chunk.empty()
	var mixed := Chunk.empty()
	var sparse := Chunk.empty()
	for y in range(Chunk.SIDE):
		for z in range(Chunk.SIDE):
			for x in range(Chunk.SIDE):
				var i := 2 * Chunk.index(Vector3i(x, y, z))
				var height := 4 + int(x / 4) + int(z / 8)
				solid.encode_u16(i, codes["voxels/stone-block.json"])
				if y < 8:
					flat.encode_u16(i, codes["voxels/grass-block.json"] if y == 7 else codes["voxels/stone-block.json"])
				if y < height:
					mixed.encode_u16(i, codes["voxels/dirt-block.json"] if y + 1 < height else codes["voxels/grass-block.json"])
				elif y == height and x % 4 == 3:
					mixed.encode_u16(i, codes["voxels/grass-slope.json"] + (z % 4))
				if x == z and y == 7:
					sparse.encode_u16(i, codes["voxels/wood-stair.json"] + x % 8)
	var surrounded := {}
	for side in Geometry.DIRECTIONS:
		surrounded[side] = solid
	_measure("empty", Chunk.empty(), {})
	_measure("solid", solid, {})
	_measure("enclosed", solid, surrounded)
	_measure("flat", flat, {})
	_measure("terraces", mixed, {Vector3i.LEFT: mixed, Vector3i.RIGHT: mixed})
	_measure("sparse", sparse, {})
	quit()


func _measure(label: String, bytes: PackedByteArray, neighbors: Dictionary) -> void:
	var prepared := renderer.prepare(bytes, neighbors)
	var vertices := 0
	var triangles := 0
	for arrays: Array in prepared["surfaces"].values():
		var count: int = arrays[Mesh.ARRAY_VERTEX].size()
		vertices += count
		triangles += int((count if arrays[Mesh.ARRAY_INDEX] == null else arrays[Mesh.ARRAY_INDEX].size()) / 3)
	var client: Array[int] = []
	var server: Array[int] = []
	for iteration in range(RUNS):
		var start := Time.get_ticks_usec()
		renderer.prepare(bytes, neighbors)
		client.append(Time.get_ticks_usec() - start)
		start = Time.get_ticks_usec()
		renderer.geometry.faces(bytes, neighbors)
		server.append(Time.get_ticks_usec() - start)
	client.sort()
	server.sort()
	print("CHUNK_BENCH ", JSON.stringify({"fixture": label, "runs": RUNS, "visual_triangles": triangles,
		"vertices": vertices, "surfaces": prepared["surfaces"].size(), "collision_triangles": int(prepared["faces"].size() / 3),
		"client_median_us": client[RUNS >> 1], "server_median_us": server[RUNS >> 1],
		"client_p95_us": client[ceili(0.95 * RUNS) - 1], "server_p95_us": server[ceili(0.95 * RUNS) - 1]}))
