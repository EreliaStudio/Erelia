extends RefCounted

const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]
const BORDER := 3
const TERRACED_GAP := 12
const HALF_WIDTH := 2

# Each street ring is horizontal at its parcel level. Links are straight
# flights of consecutive stair rows, with flat landings on either side.
static func plan(lots: Array[Rect2i], levels: Dictionary, bounds: Rect2i, sample: Callable, reserved: Dictionary = {}, blocked: Callable = Callable()) -> Dictionary:
	var constraints: Dictionary = {}
	for point: Vector2i in reserved:
		var profile: Dictionary = reserved[point]
		var orientation := int(profile["orientation"])
		constraints[point] = {"height": profile["height"], "shape": "flat" if orientation < 0 else "slope", "orientation": maxi(0, orientation), "linked": true}
	var columns: Dictionary = {}
	var owners: Dictionary = {}
	var links: Array[Dictionary] = []
	for lot in lots:
		var region := lot.grow(BORDER).intersection(bounds)
		for z in range(region.position.y, region.end.y):
			for x in range(region.position.x, region.end.x):
				var point := Vector2i(x, z)
				if _inside_lot(point, lots):
					continue
				# Keep the existing ability to extend streets over the void.
				if blocked.is_valid() and blocked.call(point):
					continue
				if constraints.has(point) and (constraints[point]["height"] != levels[lot] or constraints[point]["shape"] != "flat"):
					continue
				var distance := point.distance_squared_to(point.clamp(lot.position, lot.end - Vector2i.ONE))
				if owners.has(point) and distance >= int(owners[point]):
					continue
				owners[point] = distance
				columns[point] = {"height": levels[lot], "shape": "flat", "orientation": 0}
	if lots.is_empty():
		return {"columns": columns, "links": links, "unconnected": 0}
	var connected: Array[Rect2i] = [lots[0]]
	var remaining := lots.duplicate()
	remaining.remove_at(0)
	while not remaining.is_empty():
		var best: Dictionary = {}
		var target := Rect2i()
		var profiles := columns.duplicate()
		profiles.merge(constraints, true)
		for a in connected:
			for b in remaining:
				var candidate := _link(a, b, levels, lots, bounds, sample, profiles)
				if not candidate.is_empty() and (best.is_empty() or int(candidate["score"]) < int(best["score"])):
					best = candidate
					target = b
		if best.is_empty():
			break
		columns.merge(best["columns"], true)
		links.append({"from": best["from"], "to": best["to"], "rise": best["rise"], "stairs": best["stairs"]})
		connected.append(target)
		remaining.erase(target)
	return {"columns": columns, "links": links, "unconnected": remaining.size()}


static func _inside_lot(point: Vector2i, lots: Array[Rect2i]) -> bool:
	for lot in lots:
		if lot.has_point(point):
			return true
	return false


static func _link(a: Rect2i, b: Rect2i, levels: Dictionary, lots: Array[Rect2i], bounds: Rect2i, sample: Callable, existing: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	for axis in range(2):
		var first := a if a.position[axis] <= b.position[axis] else b
		var second := b if first == a else a
		if first.end[axis] > second.position[axis]:
			continue
		var lateral := 1 - axis
		var lower := maxi(first.position[lateral], second.position[lateral]) + HALF_WIDTH
		var upper := mini(first.end[lateral], second.end[lateral]) - HALF_WIDTH - 1
		for center in range(lower, upper + 1):
			var start := Vector2i.ZERO
			var finish := Vector2i.ZERO
			start[axis] = first.end[axis] - 1
			finish[axis] = second.position[axis]
			start[lateral] = center
			finish[lateral] = center
			var candidate := flight(start, finish, int(levels[first]), int(levels[second]), lots, bounds, sample, existing)
			if candidate.is_empty():
				continue
			# Break earthwork ties towards the middle of the shared frontage.
			candidate["score"] = int(candidate["score"]) * 32 + absi(center - ceili(float(lower + upper) / 2.0))
			if best.is_empty() or int(candidate["score"]) < int(best["score"]):
				best = candidate
	return best


# Start/end are solid flat parcel edges. All intermediate cross-sections
# have a single level and orientation. Choose the flight position that
# minimizes earthwork instead of spreading individual steps over the road.
static func flight(start: Vector2i, finish: Vector2i, start_height: int, end_height: int, lots: Array[Rect2i], bounds: Rect2i, sample: Callable, existing: Dictionary = {}) -> Dictionary:
	var displacement := finish - start
	if displacement.x != 0 and displacement.y != 0:
		return {}
	var direction := Vector2i(signi(displacement.x), signi(displacement.y))
	var length := absi(displacement.x) + absi(displacement.y) - 1
	var delta := end_height - start_height
	var rise := absi(delta)
	if length < 1 or rise > length:
		return {}
	var side := Vector2i(-direction.y, direction.x)
	var orientation := DIRECTIONS.find(direction if delta >= 0 else -direction)
	var rows: Array[Array] = []
	for i in range(1, length + 1):
		var row: Array = []
		for offset in range(-HALF_WIDTH, HALF_WIDTH + 1):
			var point := start + direction * i + side * offset
			if not bounds.has_point(point) or _inside_lot(point, lots):
				return {}
			var natural := int(sample.call(point.x, point.y)["height"])
			if natural <= 0:
				return {}
			row.append(natural)
		rows.append(row)
	var best: Dictionary = {}
	# Keep one intermediate flat row at each end when there is room.
	var margin := 1 if length >= rise + 2 else 0
	var last := length - rise - margin
	for offset in range(margin, last + 1):
		var columns: Dictionary = {}
		var score := length * 5 + rise * 8
		var valid := true
		for i in range(1, length + 1):
			var previous := start_height + signi(delta) * clampi(i - 1 - offset, 0, rise)
			var next := start_height + signi(delta) * clampi(i - offset, 0, rise)
			var height := maxi(previous, next)
			var shape := "stair" if previous != next else "flat"
			for width in range(-HALF_WIDTH, HALF_WIDTH + 1):
				var point := start + direction * i + side * width
				var natural: int = rows[i - 1][width + HALF_WIDTH]
				var earthwork := absi(natural - height)
				score += earthwork + maxi(0, earthwork - 3) * 8
				var profile := {"height": height, "shape": shape, "orientation": orientation if shape == "stair" else 0}
				if existing.has(point) and existing[point].get("linked", false) and (existing[point]["height"] != height or existing[point]["shape"] != shape or existing[point]["orientation"] != profile["orientation"]):
					valid = false
					break
				profile["linked"] = true
				columns[point] = profile
			if not valid:
				break
		if valid and (best.is_empty() or score < int(best["score"])):
			best = {"columns": columns, "score": score, "from": start, "to": finish, "rise": delta, "stairs": rise}
		if rise == 0:
			break
	return best
