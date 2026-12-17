extends RefCounted

# A worker-safe geometric prefilter over the exact collision triangles already
# generated for a chunk. This is deliberately not a walkability guarantee:
# capsule clearance, support and directed transition sweeps are separate.
const Chunk = preload("res://shared/voxel/chunk.gd")
const EPSILON := 0.00001
const QUANTIZATION := 1000.0


static func extract(faces: PackedVector3Array, coordinate: Vector3i, spacing: float = 1.0, minimum_normal_y: float = 0.6427876) -> PackedVector3Array:
	if faces.size() % 3 != 0 or not is_finite(spacing) or spacing < 0.25 or spacing > 2.0 or not is_equal_approx(float(Chunk.SIDE) / spacing, roundf(float(Chunk.SIDE) / spacing)) or not is_finite(minimum_normal_y) or minimum_normal_y <= 0.0 or minimum_normal_y > 1.0:
		return PackedVector3Array()
	var origin := Vector3(coordinate * Chunk.SIDE)
	var unique: Dictionary[Vector3i, Vector3] = {}
	for index in range(0, faces.size(), 3):
		var a := faces[index]
		var b := faces[index + 1]
		var c := faces[index + 2]
		if not a.is_finite() or not b.is_finite() or not c.is_finite():
			continue
		# Godot's collision triangles use clockwise front-face winding.
		var normal := (c - a).cross(b - a).normalized()
		if normal.y + EPSILON < minimum_normal_y:
			continue
		var pa := Vector2(a.x, a.z)
		var pb := Vector2(b.x, b.z)
		var pc := Vector2(c.x, c.z)
		var minimum := pa.min(pb).min(pc)
		var maximum := pa.max(pb).max(pc)
		# Chunk-local, deterministic sample centers. The vertical coordinate
		# stays continuous: decks, floors and ramps never collapse into columns.
		var limit := ceili(float(Chunk.SIDE) / spacing)
		var x0 := maxi(0, ceili(minimum.x / spacing - 0.5 - EPSILON))
		var z0 := maxi(0, ceili(minimum.y / spacing - 0.5 - EPSILON))
		var x1 := mini(limit - 1, floori(maximum.x / spacing - 0.5 + EPSILON))
		var z1 := mini(limit - 1, floori(maximum.y / spacing - 0.5 + EPSILON))
		for z in range(z0, z1 + 1):
			for x in range(x0, x1 + 1):
				var point := Vector2((x + 0.5) * spacing, (z + 0.5) * spacing)
				var e0 := (pb - pa).cross(point - pa)
				var e1 := (pc - pb).cross(point - pb)
				var e2 := (pa - pc).cross(point - pc)
				if minf(e0, minf(e1, e2)) < -EPSILON and maxf(e0, maxf(e1, e2)) > EPSILON:
					continue
				var y := a.y - (normal.x * (point.x - a.x) + normal.z * (point.y - a.z)) / normal.y
				var local := Vector3(point.x, y, point.y)
				var key := Vector3i(roundi(local.x * QUANTIZATION), roundi(local.y * QUANTIZATION), roundi(local.z * QUANTIZATION))
				unique[key] = origin + Vector3(key) / QUANTIZATION
	var keys := unique.keys()
	keys.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		if a.z != b.z:
			return a.z < b.z
		return a.y < b.y)
	var result := PackedVector3Array()
	for key in keys:
		result.append(unique[key])
	return result
