extends RefCounted

const MARGIN := 4
const MIN_RUN := 11
const MAX_AREA := 250000


# Approximate a taut rope around the city with outward-quantized orthogonal
# bands. The terrain is intentionally not involved in the horizontal trace.
static func plan(urban: Dictionary, bounds: Rect2i, _sample: Callable, margin: int = MARGIN, phase: Vector2i = Vector2i.ZERO) -> Dictionary:
	if urban.is_empty():
		return {}
	var rows: Dictionary = {}
	for p: Vector2i in urban:
		var span: Vector2i = rows.get(p.y, Vector2i(p.x, p.x))
		rows[p.y] = Vector2i(mini(span.x, p.x), maxi(span.y, p.x))
	var points := PackedVector2Array()
	for z: int in rows:
		var span: Vector2i = rows[z]
		points.append(Vector2(span.x - margin, z - margin))
		points.append(Vector2(span.y + 1 + margin, z - margin))
		points.append(Vector2(span.x - margin, z + 1 + margin))
		points.append(Vector2(span.y + 1 + margin, z + 1 + margin))
	var hull := Geometry2D.convex_hull(points)
	if hull.size() < 4:
		return {}
	var low := hull[0]
	var high := hull[0]
	for p in hull:
		low = low.min(p)
		high = high.max(p)
	var anchor := Vector2i(floori(low.x), floori(low.y)) + phase
	var first_z := _down(low.y, anchor.y)
	var last_z := _up(high.y, anchor.y)
	var box := Rect2i(_down(low.x, anchor.x), first_z, _up(high.x, anchor.x) - _down(low.x, anchor.x), last_z - first_z)
	if box.get_area() > MAX_AREA or not bounds.grow(-3).encloses(box):
		return {}
	var result: Dictionary = {}
	for z in range(first_z, last_z, MIN_RUN):
		var span := _band(hull, z, z + MIN_RUN)
		if span.x > span.y:
			continue
		for row in range(z, z + MIN_RUN):
			for x in range(_down(span.x, anchor.x), _up(span.y, anchor.x)):
				result[Vector2i(x, row)] = true
	for p: Vector2i in urban:
		if not result.has(p):
			return {}
	return result


static func _down(value: float, anchor: int) -> int:
	return anchor + floori((value - anchor) / MIN_RUN) * MIN_RUN


static func _up(value: float, anchor: int) -> int:
	return anchor + ceili((value - anchor) / MIN_RUN) * MIN_RUN


static func _band(hull: PackedVector2Array, low: int, high: int) -> Vector2:
	var left := INF
	var right := -INF
	for i in range(hull.size() - 1):
		var a := hull[i]
		var b := hull[i + 1]
		if a.y >= low and a.y <= high:
			left = minf(left, a.x)
			right = maxf(right, a.x)
		if is_equal_approx(a.y, b.y):
			continue
		for y: int in [low, high]:
			if y < minf(a.y, b.y) or y > maxf(a.y, b.y):
				continue
			var x := lerpf(a.x, b.x, (y - a.y) / (b.y - a.y))
			left = minf(left, x)
			right = maxf(right, x)
	return Vector2(left, right)


static func _edge(mask: Dictionary, point: Vector2i) -> bool:
	for direction: Vector2i in [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]:
		if not mask.has(point + direction):
			return true
	return false


static func corners(mask: Dictionary) -> int:
	# Count convex and concave turns on grid vertices.
	var vertices: Dictionary = {}
	for p: Vector2i in mask:
		if not _edge(mask, p):
			continue
		for offset: Vector2i in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
			vertices[p + offset] = true
	var count := 0
	for p: Vector2i in vertices:
		var n := int(mask.has(p)) + int(mask.has(p - Vector2i.RIGHT)) + int(mask.has(p - Vector2i.DOWN)) + int(mask.has(p - Vector2i.ONE))
		if n == 1 or n == 3:
			count += 1
		elif n == 2 and ((mask.has(p) and mask.has(p - Vector2i.ONE)) or (mask.has(p - Vector2i.RIGHT) and mask.has(p - Vector2i.DOWN))):
			count += 2
	return count
