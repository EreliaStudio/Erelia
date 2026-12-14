extends RefCounted

const WIDTH := 5
const MAX_LENGTH := 24
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]


const MIN_GATE_SPACING := 16
const EXTRA_GATE_SPACING := 24


# Give each viable side an access first, then fill long perimeter sections.
# Gate count follows usable perimeter rather than the Guild Hall level.
static func plan(footprint: Dictionary, bounds: Rect2i, elevation: int, sample: Callable, local_height: Callable = Callable()) -> Array[Dictionary]:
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
				candidates.append(candidate)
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
	return true


static func _select(candidate: Dictionary, selected: Array[Dictionary], occupied: Dictionary) -> void:
	selected.append(candidate)
	for column in candidate["columns"]:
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
			row.append(int(column["height"]))
		rows.append(row)
		if not best.is_empty() and distance * 5 >= best["score"]:
			break
		if distance < 3:
			continue
		var target := int(row[2])
		var delta := target - elevation
		if target < 2 or absi(delta) > distance - 3:
			continue
		# Two complete natural landing rows, not a road ending over the void.
		if not _landing(row, target) or not _landing(rows[distance - 2], target):
			continue
		var candidate := _profile(point, direction, rows, elevation, target)
		if best.is_empty() or candidate["score"] < best["score"]:
			best = candidate
	return best


static func _landing(row: Array, height: int) -> bool:
	for value in row:
		if value != height:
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
			var natural := int(rows[distance - 1][offset + 2])
			score += 20 if natural == 0 else absi(height - natural)
			columns[p] = {"height": height, "shape": shape, "orientation": orientation}
	return {"point": point, "direction": direction, "length": length, "target": target, "style": transition, "columns": columns, "score": score}
