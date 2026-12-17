extends RefCounted

const Prefab = preload("res://shared/voxel/prefab.gd")
const SIZES := {"corner": Vector2i(5, 5), "straight": Vector2i(7, 3), "joint": Vector2i(1, 3), "gate": Vector2i(7, 3)}
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]


# Centered ground pivot. Corner arms face +X and +Z; straights run along X.
static func valid_module(kind: String, prefab: Dictionary) -> bool:
	if not SIZES.has(kind) or prefab.is_empty():
		return false
	var size := Prefab.coordinate(prefab["size"])
	var anchor := Prefab.coordinate(prefab["anchor"])
	if Vector2i(size.x, size.z) != SIZES[kind] or anchor != Vector3i(size.x / 2, 0, size.z / 2) or size.y < 2:
		return false
	var occupied: Dictionary = {}
	for cell in prefab["cells"]:
		if cell["voxel"] == Prefab.AIR:
			continue
		var point := Prefab.coordinate(cell["position"]) - anchor
		occupied[point] = true
		if kind == "gate" and absi(point.x) <= 2 and point.y < 4:
			return false
	if kind == "gate":
		for x in range(-3, 4):
			if not occupied.has(Vector3i(x, 4, 0)):
				return false
		for x in [-3, 3]:
			for y in range(4):
				if not occupied.has(Vector3i(x, y, 0)):
					return false
		return true
	for p in _core(kind):
		for y in range(2):
			if not occupied.has(Vector3i(p.x, y, p.y)):
				return false
	return true


static func _core(kind: String) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	match kind:
		"corner":
			result = [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.RIGHT * 2, Vector2i.DOWN, Vector2i.DOWN * 2]
		"straight", "gate":
			for x in range(-3, 4):
				result.append(Vector2i(x, 0))
		_:
			result.append(Vector2i.ZERO)
	return result


static func _rotate(point: Vector2i, turns: int) -> Vector2i:
	var p := Prefab.rotate(Vector3i(point.x, 0, point.y), turns)
	return Vector2i(p.x, p.z)


# Build the unit centerline, including concave joins.
static func perimeter(footprint: Dictionary) -> Dictionary:
	var remaining: Dictionary = {}
	var outside: Dictionary = {}
	for p: Vector2i in footprint:
		for d: Vector2i in DIRECTIONS:
			if not footprint.has(p + d):
				remaining[p] = true
				outside[p + d] = true
	for p: Vector2i in outside:
		for i in range(4):
			var a: Vector2i = DIRECTIONS[i]
			var b: Vector2i = DIRECTIONS[(i + 1) % 4]
			if footprint.has(p + a) and footprint.has(p + b) and footprint.has(p + a + b):
				remaining[p] = true
	return remaining


# Prefer an enclosure with enough room for the widest wall module.
static func clear_of_structures(footprint: Dictionary, structures: Dictionary) -> bool:
	for p: Vector2i in perimeter(footprint):
		for z in range(-2, 3):
			for x in range(-2, 3):
				if structures.has(p + Vector2i(x, z)):
					return false
	return true


static func plan(footprint: Dictionary, routes: Array[Dictionary], bounds: Rect2i, sample: Callable = Callable(), fallback: int = 1, structures: Dictionary = {}, road_columns: Dictionary = {}) -> Array[Dictionary]:
	var remaining := perimeter(footprint)
	var heights := levels(remaining, sample, fallback)
	var result: Array[Dictionary] = []
	var protected: Dictionary = structures.duplicate()
	protected.merge(road_columns)
	for route in routes:
		var p: Vector2i = route["point"]
		var d: Vector2i = route["direction"]
		var side := Vector2i(-d.y, d.x)
		var turns := 0 if d.y != 0 else 1
		if not remaining.has(p) or not remaining.has(p + side * 3) or not remaining.has(p - side * 3):
			continue
		for depth in range(-2, 3):
			for offset in range(-2, 3):
				protected[p + d * depth + side * offset] = true
		# Keep both gate pillars intact: a wider junction or a parallel
		# existing road cannot be treated as a five-wide framed opening.
		var obstacles := structures.duplicate()
		var height := int(route.get("elevation", heights[p]))
		for column in module_columns("gate", p, turns):
			if not road_columns.has(column):
				continue
			var offset: Vector2i = column - p
			var profile: Variant = road_columns[column]
			# A raised lane would cause the actual stamping pass to clip
			# the lintel. Reject that module rather than mislabeling a gap.
			if absi(offset.x * side.x + offset.y * side.y) > 2 or (profile is Dictionary and int(profile.get("height", height)) > height):
				obstacles[column] = true
		if _fits(remaining, obstacles, bounds, "gate", p, turns):
			_reserve(result, remaining, "gate", p, turns)
			result.back()["height"] = height
	for point in protected:
		remaining.erase(point)
	var points := remaining.keys()
	points.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	for p: Vector2i in points:
		if not remaining.has(p):
			continue
		for turns in range(4):
			var a := _rotate(Vector2i.RIGHT, turns)
			var b := _rotate(Vector2i.DOWN, turns)
			if remaining.has(p - a) or remaining.has(p - b):
				continue
			if _fits(remaining, protected, bounds, "corner", p, turns):
				_reserve(result, remaining, "corner", p, turns)
				break
	for p: Vector2i in points:
		if not remaining.has(p):
			continue
		for turns in range(2):
			var center := p + (Vector2i.RIGHT if turns == 0 else Vector2i.DOWN) * 3
			if _fits(remaining, protected, bounds, "straight", center, turns):
				_reserve(result, remaining, "straight", center, turns)
				break
	for p: Vector2i in points:
		if not remaining.has(p):
			continue
		var turns := 0 if heights.has(p + Vector2i.RIGHT) or heights.has(p + Vector2i.LEFT) else 1
		if not _fits(remaining, protected, bounds, "joint", p, turns):
			turns = 1 - turns
		if _fits(remaining, protected, bounds, "joint", p, turns):
			_reserve(result, remaining, "joint", p, turns)
	for module in result:
		# A rigid span must clear the highest terrace under its centerline.
		# Keep the grade of every gate tied to its approved crossing.
		if module.has("height"):
			continue
		var height: int = heights[module.pivot]
		for offset in _core(module.kind):
			var column: Vector2i = module.pivot + _rotate(offset, module.turns)
			height = maxi(height, int(heights[column]))
		module["height"] = height
	return result


# Measure the real tiled centerline, including the gate lintels, rather
# than counting the desired gates as if every prefab could be placed.
static func uncovered(footprint: Dictionary, modules: Array[Dictionary]) -> Dictionary:
	var result := perimeter(footprint)
	for module in modules:
		for point in _core(module["kind"]):
			result.erase(module["pivot"] + _rotate(point, int(module["turns"])))
	return result


# An oblique crossing can span more than the five clear lanes in a gate.
# Extend a lintel between two existing, solid wall cores only on straight
# runs. Never invent supports inside a road or a reserved structure.
static func road_spans(modules: Array[Dictionary], gaps: Dictionary, roads: Dictionary, structures: Dictionary, ceiling: int) -> Array[Dictionary]:
	var supports: Dictionary = {}
	var spans: Array[Dictionary] = []
	if gaps.is_empty():
		return spans
	for module in modules:
		for offset in _core(module.kind):
			if module.kind == "gate" and absi(offset.x) < 3:
				continue
			var point: Vector2i = module.pivot + _rotate(offset, module.turns)
			if not roads.has(point):
				supports[point] = module.height
	for axis: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
		for start: Vector2i in gaps.keys():
			var left := start - axis
			if not supports.has(left) or not gaps.has(start):
				continue
			var end := start
			var height := 0
			while gaps.has(end) and not structures.has(end):
				if roads.has(end):
					height = maxi(height, int(roads[end]["height"]) + 4)
				end += axis
			if height == 0 or not supports.has(end) or start.distance_squared_to(end) > 15 * 15:
				continue
			height = maxi(height, maxi(supports[left], supports[end]) + 3)
			if height + 1 >= ceiling:
				continue
			spans.append({"from": left, "to": end, "direction": axis, "height": height,
				"left_base": supports[left], "right_base": supports[end]})
			var cursor := start
			while cursor != end:
				gaps.erase(cursor)
				cursor += axis
	return spans


static func _fits(remaining: Dictionary, protected: Dictionary, bounds: Rect2i, kind: String, pivot: Vector2i, turns: int) -> bool:
	for p in _core(kind):
		var column := pivot + _rotate(p, turns)
		if not remaining.has(column):
			return false
	for p in module_columns(kind, pivot, turns):
		if protected.has(p) or not bounds.has_point(p):
			return false
	return true


static func module_columns(kind: String, pivot: Vector2i, turns: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var size: Vector2i = SIZES[kind]
	for z in range(-int(size.y / 2), int(size.y / 2) + 1):
		for x in range(-int(size.x / 2), int(size.x / 2) + 1):
			result.append(pivot + _rotate(Vector2i(x, z), turns))
	return result


static func _reserve(result: Array[Dictionary], remaining: Dictionary, kind: String, pivot: Vector2i, turns: int) -> void:
	result.append({"kind": kind, "pivot": pivot, "turns": turns})
	for p in _core(kind):
		remaining.erase(pivot + _rotate(p, turns))



# Propagate the nearest supported perimeter elevation into the void only.
# A lower terrace is a seed, just like a higher one, never an empty cell.
static func levels(line: Dictionary, sample: Callable, fallback: int) -> Dictionary:
	var result: Dictionary = {}
	var queue: Array[Vector2i] = []
	var points := line.keys()
	points.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	for p: Vector2i in points:
		var height := int(sample.call(p)) if sample.is_valid() else fallback
		if height > 0:
			result[p] = height
			queue.append(p)
	var cursor := 0
	while cursor < queue.size():
		var p := queue[cursor]
		cursor += 1
		for direction: Vector2i in DIRECTIONS:
			var next := p + direction
			if line.has(next) and not result.has(next):
				result[next] = result[p]
				queue.append(next)
	for p: Vector2i in points:
		if not result.has(p):
			result[p] = fallback
	return result

