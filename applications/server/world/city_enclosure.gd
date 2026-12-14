extends RefCounted

const MARGIN := 4
const MIN_RUN := 11
const TURN_COST := 40
const AREA_COST := 2
const MAX_AREA := 250000

# Start from a compact enclosing rectangle. Remove large empty corner
# rectangles only if their saved area pays for the two additional turns.
# This yields an orthogonal enclosure with long modular wall runs rather
# than reproducing every street recess. The protected mask is never cut.
static func plan(urban: Dictionary, bounds: Rect2i, sample: Callable) -> Dictionary:
	if urban.is_empty():
		return {}
	var first: Vector2i = urban.keys()[0]
	var area := Rect2i(first, Vector2i.ONE)
	for p: Vector2i in urban:
		area = area.merge(Rect2i(p, Vector2i.ONE))
	area = area.grow(MARGIN).intersection(bounds.grow(-2))
	if not area.has_area() or area.get_area() > MAX_AREA:
		return {}
	for p: Vector2i in urban:
		if not area.has_point(p):
			return {}
	var required: Dictionary = {}
	for p: Vector2i in urban:
		for z in range(-MARGIN, MARGIN + 1):
			for x in range(-MARGIN, MARGIN + 1):
				var q := p + Vector2i(x, z)
				if area.has_point(q):
					required[q] = true
	var cuts: Array[Vector2i] = [Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO]
	# Four corners: NW, NE, SE, SW. Adjacent cuts must leave a straight
	# run long enough for a corner and at least one modular wall section.
	for corner in range(4):
		var best := Vector2i.ZERO
		var best_gain := 0
		var left := corner == 0 or corner == 3
		var top := corner < 2
		var neighbor_x := corner ^ 1
		var neighbor_z := 3 - corner
		var width_limit := area.size.x - MIN_RUN - cuts[neighbor_x].x
		var depth_limit := area.size.y - MIN_RUN - cuts[neighbor_z].y
		var free_width := width_limit
		for depth in range(1, depth_limit + 1):
			var z := area.position.y + depth - 1 if top else area.end.y - depth
			for dx in range(free_width):
				var x := area.position.x + dx if left else area.end.x - 1 - dx
				if required.has(Vector2i(x, z)):
					free_width = dx
					break
			if free_width < MIN_RUN:
				break
			if depth < MIN_RUN:
				continue
			# Opposite corners cannot intersect, even on a diagonal.
			var opposite := cuts[(corner + 2) % 4]
			var width := free_width
			if depth + opposite.y > area.size.y:
				width = mini(width, area.size.x - opposite.x - MIN_RUN)
			if width < MIN_RUN:
				continue
			var gain := width * depth * AREA_COST - 2 * TURN_COST
			if gain > best_gain:
				best_gain = gain
				best = Vector2i(width, depth)
		cuts[corner] = best
	var result: Dictionary = {}
	for z in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var local := Vector2i(x, z) - area.position
			if (local.x < cuts[0].x and local.y < cuts[0].y) or (local.x >= area.size.x - cuts[1].x and local.y < cuts[1].y) or (local.x >= area.size.x - cuts[2].x and local.y >= area.size.y - cuts[2].y) or (local.x < cuts[3].x and local.y >= area.size.y - cuts[3].y):
				continue
			result[Vector2i(x, z)] = true
	# Do not erect a new enclosure over an unsupported island edge.
	for p: Vector2i in result:
		if _edge(result, p) and int(sample.call(p.x, p.y)["height"]) <= 0:
			return {}
	return result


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
