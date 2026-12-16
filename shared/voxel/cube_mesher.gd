extends RefCounted

# A bit in a row represents a whole opaque cell. Keep a projection for
# each axis so a single AND-NOT culls a row of internal faces.
const Chunk = preload("res://shared/voxel/chunk.gd")
const N := Chunk.SIDE
const AREA := N * N
const U_AXIS := [2, 0, 0]
const V_AXIS := [1, 2, 1]

var details: Array[Vector3i] = []
var clipped: Array[Vector4i] = []
var _rows := PackedInt32Array()
var _plane := PackedInt32Array()


# Reject anything without a complete unit square and a repeating affine
# UV mapping. Rotations and reflections are encoded in the original corners.
static func uv_axes(polygon: Dictionary, side: Vector3i) -> Vector2i:
	var vertices: Array = polygon["vertices"]
	if vertices.size() != 4 or polygon["normal"] != Vector3(side):
		return Vector2i(-1, -1)
	var axes := Vector2i(-1, -1)
	for i in range(4):
		var p: Vector3 = vertices[i]["position"]
		var uv: Vector2 = vertices[i]["uv"]
		var edge: Vector3 = vertices[(i + 1) % 4]["position"] - p
		var delta: Vector2 = vertices[(i + 1) % 4]["uv"] - uv
		if p != p.round() or uv != uv.round() or edge.length_squared() != 1.0 or delta.length_squared() != 1.0:
			return Vector2i(-1, -1)
		var axis := edge.abs().max_axis_index()
		var component := delta.abs().max_axis_index()
		if axes[component] != -1 and axes[component] != axis:
			return Vector2i(-1, -1)
		axes[component] = axis
	return axes


func scan(bytes: PackedByteArray, neighbors: Dictionary, cubes: PackedByteArray, directions: Array, emit: Callable) -> void:
	_rows.resize(3 * AREA)
	_plane.resize(AREA)
	var has_cubes := false
	for i in range(Chunk.CELL_COUNT):
		var code := bytes.decode_u16(i * 2)
		if code == 0:
			continue
		var x := i % N
		var y := int(i / AREA)
		var z := int(i / N) % N
		if not cubes[code]:
			details.append(Vector3i(x, y, z))
			continue
		has_cubes = true
		_rows[x * N + y] |= 1 << z
		_rows[AREA + y * N + z] |= 1 << x
		_rows[2 * AREA + z * N + y] |= 1 << x
	if not has_cubes:
		return
	for face in range(directions.size()):
		_sweep(bytes, neighbors.get(directions[face], PackedByteArray()), cubes, face, emit)


func _sweep(bytes: PackedByteArray, neighbor: PackedByteArray, cubes: PackedByteArray, face: int, emit: Callable) -> void:
	var axis := face >> 1
	var sign := -1 if face % 2 == 0 else 1
	var step: int = Chunk.DEPTH[axis]
	var right: int = Chunk.ACROSS[axis]
	var down: int = Chunk.DOWN[axis]
	for depth in range(N):
		var border := depth + sign < 0 or depth + sign >= N
		var row := axis * AREA + depth * N
		var active := false
		for v in range(N):
			var bits := _rows[row + v]
			if not border:
				bits &= ~_rows[row + sign * N + v]
			if bits == 0:
				continue
			var start := depth * step + v * down
			for u in range(N):
				if (bits & (1 << u)) == 0:
					continue
				var index := start + u * right
				var other := 0
				if border:
					if not neighbor.is_empty():
						other = neighbor.decode_u16((index - sign * (N - 1) * step) * 2)
				elif not details.is_empty():
					other = bytes.decode_u16((index + sign * step) * 2)
				if other == 0:
					_plane[v * N + u] = bytes.decode_u16(index * 2)
					active = true
				elif not cubes[other]:
					# A partial blocker still needs exact polygon subtraction.
					clipped.append(Vector4i(index % N, int(index / AREA), int(index / N) % N, face))
		if active:
			_rectangles(axis, depth, face, emit)


# Width first, then height. Consume every covered entry before reusing
# the plane. Identical codes guarantee the same material and orientation.
func _rectangles(axis: int, depth: int, face: int, emit: Callable) -> void:
	for i in range(AREA):
		var code := _plane[i]
		if code == 0:
			continue
		var u := i % N
		var v := int(i / N)
		var width := 1
		while u + width < N and _plane[i + width] == code:
			width += 1
		var height := 1
		while v + height < N:
			var j := i + height * N
			var matched := 0
			while matched < width and _plane[j + matched] == code:
				matched += 1
			if matched != width:
				break
			height += 1
		for y in range(height):
			for x in range(width):
				_plane[i + y * N + x] = 0
		var origin := Vector3.ZERO
		origin[axis] = depth
		origin[U_AXIS[axis]] = u
		origin[V_AXIS[axis]] = v
		var size := Vector3.ONE
		size[U_AXIS[axis]] = width
		size[V_AXIS[axis]] = height
		emit.call(code, face, origin, size)
