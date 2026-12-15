extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")

# Immutable chunk-local edits. Keep the terrain below the cut/fill base,
# fill down to solid material, clear headroom and preserve other columns.
static func compile(columns: Dictionary, codes: Dictionary, material: String) -> Dictionary:
	var patches: Dictionary = {}
	var stone: int = codes["voxels/stone-block.json"]
	for point: Vector2i in columns:
		var profile: Dictionary = columns[point]
		var height: int = profile["height"]
		var base: int = profile["base"]
		var orientation: int = profile["orientation"]
		var surface: int = codes[material] if orientation < 0 else int(codes["voxels/stone-slope.json"]) + orientation
		var top := maxi(height + 3, int(profile["natural"]) + 3)
		for y in range(base, top):
			var coordinate := Chunk.coordinate(Vector3(point.x, y, point.y))
			if not patches.has(coordinate):
				patches[coordinate] = {}
			var local := Vector3i(point.x, y, point.y) - coordinate * Chunk.SIDE
			var code := stone if y < height - 1 else (surface if y == height - 1 else 0)
			patches[coordinate][Chunk.index(local)] = code
	return patches


static func apply(bytes: PackedByteArray, edits: Dictionary) -> PackedByteArray:
	if bytes.size() != Chunk.BYTE_COUNT:
		return bytes
	for index in edits:
		bytes.encode_u16(int(index) * 2, int(edits[index]))
	return bytes
