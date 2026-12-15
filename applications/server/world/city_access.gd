extends RefCounted

const RoadRoute = preload("res://shared/voxel/road_route.gd")

const WIDTH := 5
const MAX_LENGTH := 24
const MAX_APPROACH := 32
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]


const MIN_GATE_SPACING := 16
const EXTRA_GATE_SPACING := 24


# Give each viable side an access first, then fill long perimeter sections.
# Gate count follows usable perimeter rather than the Guild Hall level.
static func plan(footprint: Dictionary, bounds: Rect2i, elevation: int, sample: Callable, local_height: Callable = Callable(), compatible: Callable = Callable()) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	var points := footprint.keys()
	for direction: Vector2i in DIRECTIONS:
		var side := Vector2i(-direction.y, direction.x)
		for point: Vector2i in points:
			if footprint.has(point + direction) or posmod(point.x * side.x + point.y * side.y, 3) != 0:
				continue
			if not _edge(footprint, point, direction, side):
				continue
			var height := int(local_height.call(point)) if local_height.is_valid() else elevation
			if height <= 0:
				continue
			if local_height.is_valid() and not _flat_gate(footprint, point, direction, height, local_height):
				continue
			var candidate := _route(footprint, bounds, height, sample, point, direction)
			if not candidate.is_empty():
				candidate["elevation"] = height
				if not compatible.is_valid() or compatible.call(candidate):
					candidates.append(candidate)
	return _choose(candidates)


# Gates are on the simplified enclosure, not on the raw street boundary.
# A five-wide approach must meet an existing flat street without crossing
# a building or a stair flight. Only the approach is terraced.
static func plan_enclosure(footprint: Dictionary, urban: Dictionary, bounds: Rect2i, sample: Callable, compatible: Callable = Callable()) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	for direction: Vector2i in DIRECTIONS:
		var side := Vector2i(-direction.y, direction.x)
		for point: Vector2i in footprint:
			if footprint.has(point + direction) or posmod(point.x * side.x + point.y * side.y, 3) != 0:
				continue
			if not _edge(footprint, point, direction, side):
				continue
			var straight := true
			for offset in range(-5, 6):
				if not footprint.has(point + side * offset) or footprint.has(point + side * offset + direction):
					straight = false
					break
			if not straight:
				continue
			var approach := _approach(footprint, urban, sample, point, direction)
			if approach.is_empty():
				continue
			var height: int = approach["height"]
			var candidate := _route(footprint, bounds, height, sample, point, direction)
			if candidate.is_empty():
				continue
			candidate["elevation"] = height
			candidate["approach"] = approach["columns"]
			candidate["score"] += approach["score"]
			if not compatible.is_valid() or compatible.call(candidate):
				candidates.append(candidate)
	return _choose(candidates)


# City accesses use stairs; an existing or reserved exterior ramp must
# retain its own profile. Flat shared columns must match exactly.
static func compatible_profiles(route: Dictionary, reserved: Dictionary) -> bool:
	var profiles: Dictionary = route["columns"].duplicate()
	profiles.merge(route.get("approach", {}), true)
	for point: Vector2i in profiles:
		if not reserved.has(point):
			continue
		var profile: Dictionary = profiles[point]
		var prior: Dictionary = reserved[point]
		if profile["height"] != prior["height"] or profile["shape"] != "flat" or prior["orientation"] != -1:
			return false
	var endpoint: Vector2i = route["point"] + route["direction"] * int(route["length"])
	for z in range(-2, 3):
		for x in range(-2, 3):
			var point := endpoint + Vector2i(x, z)
			if reserved.has(point) and (reserved[point]["height"] != route["target"] or reserved[point]["orientation"] != -1):
				return false
	return true


# Match existing road crossings without grading or moving the road.
# A gate requires a straight perimeter span and a continuous crossing.
static func road_crossings(footprint: Dictionary, roads: Dictionary) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	for point: Vector2i in footprint:
		if not roads.has(point):
			continue
		for direction: Vector2i in DIRECTIONS:
			var side := Vector2i(-direction.y, direction.x)
			if not _edge(footprint, point, direction, side):
				continue
			if not roads.has(point - direction) or not roads.has(point + direction):
				continue
			if not roads.has(point + side) or not roads.has(point - side):
				continue
			if roads.has(point + side * 3) or roads.has(point - side * 3):
				continue
			var height := int(roads[point]["height"])
			var width := 0
			for offset in range(-2, 3):
				var lane := point + side * offset
				if roads.has(lane):
					width += 1
			candidates.append({"point": point, "direction": direction, "elevation": height, "score": -width, "columns": {}, "length": 0, "target": height, "style": "preserved"})
	candidates.sort_custom(_before)
	var result: Array[Dictionary] = []
	for candidate in candidates:
		if _available(candidate, result, {}, 7):
			result.append(candidate)
	return result


static func _approach(footprint: Dictionary, urban: Dictionary, sample: Callable, point: Vector2i, direction: Vector2i) -> Dictionary:
	var side := Vector2i(-direction.y, direction.x)
	var rows: Array[Vector2i] = []
	for distance in range(MAX_APPROACH + 1):
		var touched := 0
		var height := -1
		var valid := true
		for offset in range(-2, 3):
			var p := point - direction * distance + side * offset
			if not footprint.has(p):
				return {}
			if urban.has(p):
				touched += 1
				var profile: Dictionary = urban[p]
				if height < 0:
					height = int(profile["height"])
				if profile.get("shape", "") != "flat" or int(profile["height"]) != height:
					valid = false
			if touched == 0 and int(sample.call(p.x, p.y)["height"]) <= 0:
				return {}
		if touched > 0:
			if touched != WIDTH or not valid or distance == 0:
				return {}
			var columns: Dictionary = {}
			var score := distance * WIDTH
			for p in rows:
				var natural := int(sample.call(p.x, p.y)["height"])
				if natural <= 0 or absi(height - natural) > 9:
					return {}
				score += absi(height - natural)
				columns[p] = {"height": height, "shape": "flat", "orientation": 0}
			return {"columns": columns, "height": height, "score": score}
		for offset in range(-2, 3):
			rows.append(point - direction * distance + side * offset)
	return {}


static func _choose(candidates: Array[Dictionary]) -> Array[Dictionary]:
	candidates.sort_custom(_before)
	var result: Array[Dictionary] = []
	var occupied: Dictionary = {}
	var served: Dictionary = {}
	for candidate in candidates:
		var direction: Vector2i = candidate["direction"]
		if served.has(direction) or not _available(candidate, result, occupied, MIN_GATE_SPACING):
			continue
		_select(candidate, result, occupied)
		served[direction] = true
	for candidate in candidates:
		if _available(candidate, result, occupied, EXTRA_GATE_SPACING):
			_select(candidate, result, occupied)
	return result


static func _flat_gate(footprint: Dictionary, point: Vector2i, direction: Vector2i, height: int, local_height: Callable) -> bool:
	var side := Vector2i(-direction.y, direction.x)
	for depth in range(2):
		for offset in range(-2, 3):
			var p := point - direction * depth + side * offset
			if not footprint.has(p) or int(local_height.call(p)) != height or footprint[p].get("shape", "flat") != "flat":
				return false
	return true


static func _before(a: Dictionary, b: Dictionary) -> bool:
	if a["score"] != b["score"]:
		return a["score"] < b["score"]
	if a["direction"] != b["direction"]:
		return DIRECTIONS.find(a["direction"]) < DIRECTIONS.find(b["direction"])
	var first: Vector2i = a["point"]
	var second: Vector2i = b["point"]
	return first.y < second.y or (first.y == second.y and first.x < second.x)


static func _available(candidate: Dictionary, selected: Array[Dictionary], occupied: Dictionary, spacing: int) -> bool:
	var point: Vector2i = candidate["point"]
	for gate in selected:
		var other: Vector2i = gate["point"]
		if point.distance_squared_to(other) < spacing * spacing:
			return false
	for column in candidate["columns"]:
		if occupied.has(column):
			return false
	for column in candidate.get("approach", {}):
		if occupied.has(column):
			return false
	return true


static func _select(candidate: Dictionary, selected: Array[Dictionary], occupied: Dictionary) -> void:
	selected.append(candidate)
	for column in candidate["columns"]:
		occupied[column] = true
	for column in candidate.get("approach", {}):
		occupied[column] = true


static func _edge(footprint: Dictionary, point: Vector2i, direction: Vector2i, side: Vector2i) -> bool:
	for offset in range(-3, 4):
		var p := point + side * offset
		if not footprint.has(p) or not footprint.has(p - direction) or footprint.has(p + direction):
			return false
	return true


static func _route(footprint: Dictionary, bounds: Rect2i, elevation: int, sample: Callable, point: Vector2i, direction: Vector2i) -> Dictionary:
	var side := Vector2i(-direction.y, direction.x)
	var rows: Array[Array] = []
	var best: Dictionary = {}
	for distance in range(1, MAX_LENGTH + 1):
		var row: Array = []
		for offset in range(-2, 3):
			var p := point + direction * distance + side * offset
			if not bounds.has_point(p) or footprint.has(p):
				return best
			var column: Dictionary = sample.call(p.x, p.y)
			row.append(column)
		rows.append(row)
		if not best.is_empty() and distance * 5 >= best["score"]:
			break
		if distance < 3:
			continue
		var target := int(row[2]["height"])
		var delta := target - elevation
		if target < 2 or absi(delta) > maxi(0, distance - 4):
			continue
		# The detailed planner requires a five-by-five flat pad, including
		# the final three access rows and two rows beyond the access.
		# Natural lanes need not have identical heights: bounded grading
		# to the constructed landing height is valid.
		if not _road_landing(footprint, bounds, sample, point + direction * distance, target):
			continue
		var candidate := _profile(point, direction, rows, elevation, target)
		if not candidate.is_empty() and (best.is_empty() or candidate["score"] < best["score"]):
			best = candidate
	return best


static func _road_landing(footprint: Dictionary, bounds: Rect2i, sample: Callable, center: Vector2i, height: int) -> bool:
	for z in range(-2, 3):
		for x in range(-2, 3):
			var p := center + Vector2i(x, z)
			if not bounds.has_point(p) or footprint.has(p):
				return false
			var column: Dictionary = sample.call(p.x, p.y)
			var surface := int(column.get("height", 0))
			var bottom := int(column.get("bottom", 0))
			if surface <= bottom or bottom < 0 or bottom >= height or absi(surface - height) > RoadRoute.EARTHWORK:
				return false
	return true


static func _profile(point: Vector2i, direction: Vector2i, rows: Array[Array], elevation: int, target: int) -> Dictionary:
	var columns: Dictionary = {}
	var side := Vector2i(-direction.y, direction.x)
	var delta := target - elevation
	var rise := signi(delta)
	var length := rows.size()
	var orientation := DIRECTIONS.find(direction if rise > 0 else -direction)
	var score := length * 5 + absi(delta) * 4
	var transition := "flat" if delta == 0 else "stair"
	for distance in range(1, length + 1):
		var previous := elevation + rise * clampi(distance - 2, 0, absi(delta))
		var next := elevation + rise * clampi(distance - 1, 0, absi(delta))
		var height := maxi(previous, next)
		var shape := transition if next != previous else "flat"
		for offset in range(-2, 3):
			var p := point + direction * distance + side * offset
			var column: Dictionary = rows[distance - 1][offset + 2]
			var natural := int(column["height"])
			var bottom := int(column.get("bottom", 0))
			var support := height - (1 if shape == "flat" else 2)
			if natural <= bottom or bottom < 0 or bottom > support or absi(height - natural) > RoadRoute.EARTHWORK:
				return {}
			score += absi(height - natural)
			columns[p] = {"height": height, "shape": shape, "orientation": orientation}
	return {"point": point, "direction": direction, "length": length, "target": target, "style": transition, "columns": columns, "score": score}
