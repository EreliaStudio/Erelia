extends RefCounted

# A detailed, bounded search over supported flat landings and straight ramp
# flights. A route is returned only after all of its width has been checked.
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]
const DIAGONALS := [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, -1), Vector2i(-1, 1)]
const STEP_COST := 10
const DIAGONAL_COST := 14
const ELEVATION_COST := 24
const SHARP_TURN_COST := 24
const LOCAL_DISTANCE := 48
const EARTHWORK := 3
const MAX_RISE := 6
const MAX_VISITS := 60000

var landings: Dictionary = {}
var existing: Dictionary = {}
var departures: Dictionary = {}
var _rejected: Dictionary = {}
var _bounds: Rect2i
var _ceiling: int
var _sample: Callable
var _blocked: Callable
var _radius: int
var _samples: Dictionary = {}
var _pads: Dictionary = {}
var _heap: Array[Array] = []
var _sequence := 0


func plan(size: Vector3i, sample: Callable, start: Vector2i, finish: Vector2i, width: int, blocked: Callable = Callable(), corridor: Array = []) -> Dictionary:
	if not _configure(size, sample, width, blocked):
		return {"error": "invalid_road_arguments"}
	if _pad(start).is_empty() or _pad(finish).is_empty():
		return {"error": "unsupported_road_endpoint"}
	# First refine the proposed coarse corridor. Widen it once if necessary.
	# A failed or budget-limited search is never reported as a physical link.
	if not corridor.is_empty():
		for margin in [16, 48]:
			var allowed: Dictionary = {}
			var tile := 16
			for point: Vector2i in corridor:
				var center := Vector2i(floori(float(point.x) / tile), floori(float(point.y) / tile))
				for z in range(-ceili(float(margin) / tile), ceili(float(margin) / tile) + 1):
					for x in range(-ceili(float(margin) / tile), ceili(float(margin) / tile) + 1):
						allowed[center + Vector2i(x, z)] = true
			var result := _search(start, finish, allowed, tile)
			if not result.has("error"):
				return result
	for retry in range(8):
		var result := _search(start, finish, {}, 16)
		if not result.has("conflict"):
			return result
		# A hairpin may overlap the preceding ramp. Exclude only the
		# offending approach so another turn can still reach this landing.
		_rejected[result["conflict"]] = true
	return {"error": "conflicting_road_surface"}


# Recheck every landing and ramp against current obstacles and immutable
# profiles. A layout proof is not permission to overwrite constructed roads.
func replay(size: Vector3i, sample: Callable, centers: Array, width: int, blocked: Callable = Callable()) -> Dictionary:
	if centers.is_empty() or not _configure(size, sample, width, blocked):
		return {"error": "invalid_road_arguments"}
	return _validate(centers)


func _validate(centers: Array) -> Dictionary:
	var previous: Dictionary = {}
	var seen: Dictionary = {centers[0]: true}
	if _pad(centers[0]).is_empty():
		return {"error": "unsupported_road_endpoint"}
	for i in range(1, centers.size()):
		var from: Vector2i = centers[i - 1]
		var to: Vector2i = centers[i]
		var delta := to - from
		var distance := maxi(absi(delta.x), absi(delta.y))
		if seen.has(to) or (distance > 1 and delta.x != 0 and delta.y != 0) or distance == 0 or not _approach_step(from, to):
			return {"error": "invalid_road_segment"}
		if _pad(to).is_empty():
			return {"error": "unsupported_road_endpoint"}
		var rise := distance - (2 * _radius + 1)
		var difference := absi(int(_pad(to)["height"]) - int(_pad(from)["height"]))
		if (distance == 1 and (difference != 0 or not _clear_diagonal(from, delta, int(_pad(to)["height"])))) or (distance > 1 and (rise < 1 or rise > MAX_RISE or difference != rise)):
			return {"error": "invalid_road_segment"}
		previous[to] = from
		seen[to] = true
	return _assemble(centers[0], centers.back(), previous)


func _configure(size: Vector3i, sample: Callable, width: int, blocked: Callable) -> bool:
	if width not in [3, 5] or size.x <= 0 or size.y <= 0 or size.z <= 0 or not sample.is_valid():
		return false
	_bounds = Rect2i(0, 0, size.x, size.z)
	_ceiling = size.y
	_sample = sample
	_blocked = blocked
	_radius = width / 2
	_rejected.clear()
	_samples.clear()
	_pads.clear()
	_heap.clear()
	_sequence = 0
	return true


func _column(point: Vector2i) -> Dictionary:
	if not _samples.has(point):
		if not _bounds.has_point(point) or (_blocked.is_valid() and _blocked.call(point)):
			_samples[point] = {}
		else:
			_samples[point] = _sample.call(point.x, point.y)
	return _samples[point]


func _profile(point: Vector2i, height: int, orientation: int = -1) -> Dictionary:
	if landings.has(point) and (height != landings[point] or orientation != -1):
		return {}
	var prior: Dictionary = existing.get(point, {})
	if not prior.is_empty() and (prior["height"] != height or prior["orientation"] != orientation):
		return {}
	var natural := _column(point)
	var surface := int(natural.get("height", 0))
	var bottom := int(natural.get("bottom", 0))
	if surface <= bottom or bottom < 0 or height < 1 or height + 3 > _ceiling or absi(height - surface) > EARTHWORK:
		return {}
	# At least one full voxel supports each ramp's lower edge.
	if bottom > height - (2 if orientation >= 0 else 1):
		return {}
	if not prior.is_empty():
		return prior
	return {"height": height, "orientation": orientation, "base": mini(surface - 1, height - (2 if orientation >= 0 else 1)), "natural": surface}


func _height(point: Vector2i) -> int:
	if landings.has(point):
		return int(landings[point])
	if existing.has(point):
		return int(existing[point]["height"])
	return int(_column(point).get("height", 0))


func _pad(point: Vector2i) -> Dictionary:
	if _pads.has(point):
		return _pads[point]
	var height := _height(point)
	var columns: Dictionary = {}
	var cost := 0
	for z in range(-_radius, _radius + 1):
		for x in range(-_radius, _radius + 1):
			var cell := point + Vector2i(x, z)
			var profile := _profile(cell, height)
			if profile.is_empty():
				_pads[point] = {}
				return {}
			columns[cell] = profile
			cost += absi(height - int(profile["natural"]))
	var result := {"height": height, "columns": columns, "cost": cost}
	_pads[point] = result
	return result


func _flight(start: Vector2i, finish: Vector2i, direction: Vector2i, rise: int) -> Dictionary:
	var source := _pad(start)
	var target := _pad(finish)
	if target.is_empty() or absi(int(target["height"]) - int(source["height"])) != rise:
		return {}
	var height: int = source["height"]
	var sign := signi(int(target["height"]) - height)
	var orientation := DIRECTIONS.find(direction if sign > 0 else -direction)
	var side := Vector2i(-direction.y, direction.x)
	var columns: Dictionary = target["columns"].duplicate()
	var cost := int(target["cost"])
	for row in range(1, rise + 1):
		var top := maxi(height + sign * (row - 1), height + sign * row)
		for offset in range(-_radius, _radius + 1):
			var cell := start + direction * (_radius + row) + side * offset
			var profile := _profile(cell, top, orientation)
			if profile.is_empty():
				return {}
			columns[cell] = profile
			cost += absi(top - int(profile["natural"]))
	return {"columns": columns, "cost": cost}


# Check the two outside corners of a diagonal sweep as well as both
# full pads. This prevents a shortcut between obstacles or over a void.
func _clear_diagonal(point: Vector2i, step: Vector2i, height: int) -> bool:
	if step.x == 0 or step.y == 0:
		return true
	var across := Vector2i(step.x, -step.y) * _radius
	return not _profile(point + across + Vector2i(step.x, 0), height).is_empty() and not _profile(point - across + Vector2i(0, step.y), height).is_empty()


func _search(start: Vector2i, finish: Vector2i, allowed: Dictionary, tile: int) -> Dictionary:
	_heap.clear()
	_sequence = 0
	var steps := DIRECTIONS + DIAGONALS
	var distance: Dictionary = {start: 0}
	var previous: Dictionary = {}
	var closed: Dictionary = {}
	_push(start, _estimate(start, finish), _estimate(start, finish))
	while not _heap.is_empty() and closed.size() < MAX_VISITS:
		var point := _pop()
		if closed.has(point):
			continue
		closed[point] = true
		if point == finish:
			var route := _assemble(start, finish, previous)
			if not route.has("error"):
				var curved := _smooth(route["centers"])
				if not curved.is_empty():
					return curved
			return route
		var height: int = _pad(point)["height"]
		for direction: Vector2i in steps:
			var adjacent := point + direction
			if _allowed(adjacent, allowed, tile) and not closed.has(adjacent):
				var pad := _pad(adjacent)
				if not pad.is_empty() and int(pad["height"]) == height and _clear_diagonal(point, direction, height):
					var cost := STEP_COST if direction.length_squared() == 1 else DIAGONAL_COST
					_relax(point, adjacent, finish, cost + int(pad["cost"]), distance, previous)
			# Slopes have four authored orientations and must stay straight.
			if direction.length_squared() != 1:
				continue
			for rise in range(1, MAX_RISE + 1):
				var end := point + direction * (rise + 2 * _radius + 1)
				if not _allowed(end, allowed, tile) or closed.has(end):
					continue
				var target_height := _height(end)
				if target_height <= 0 or absi(target_height - height) != rise:
					continue
				var flight := _flight(point, end, direction, rise)
				if not flight.is_empty():
					_relax(point, end, finish, (rise + 2 * _radius + 1) * STEP_COST + int(flight["cost"]) + rise * ELEVATION_COST, distance, previous)
	return {"error": "road_search_budget_exhausted" if closed.size() >= MAX_VISITS else "no_supported_road_route"}


func _allowed(point: Vector2i, allowed: Dictionary, tile: int) -> bool:
	return _bounds.has_point(point) and (allowed.is_empty() or allowed.has(Vector2i(floori(float(point.x) / tile), floori(float(point.y) / tile))))


func _estimate(a: Vector2i, b: Vector2i) -> int:
	var delta := (a - b).abs()
	var diagonal := mini(delta.x, delta.y)
	return diagonal * DIAGONAL_COST + absi(delta.x - delta.y) * STEP_COST


# A landing shared by two flights cannot turn back into the previous
# sloping rows. Permit a switchback after clearing the full lane width.
func _overlaps_flight(from: Vector2i, to: Vector2i, previous: Dictionary) -> bool:
	var step := to - from
	var flight := step.length_squared() > 2
	var cursor := from
	for i in range(2 * _radius + 1):
		if not previous.has(cursor):
			return false
		var prior: Vector2i = previous[cursor]
		var incoming := cursor - prior
		var was_flight := incoming.length_squared() > 2
		if (flight or was_flight) and incoming.x * step.x + incoming.y * step.y < 0:
			return true
		if was_flight:
			break
		cursor = prior
	return false


func _approach_step(from: Vector2i, to: Vector2i) -> bool:
	var delta := to - from
	# A portal's front landing must continue straight onto an adjacent
	# flat pad. Other roads cannot use that center as a lateral junction.
	return (not departures.has(from) or delta == departures[from]) and (not departures.has(to) or -delta == departures[to])


func _relax(from: Vector2i, to: Vector2i, finish: Vector2i, cost: int, distance: Dictionary, previous: Dictionary) -> void:
	if not _approach_step(from, to):
		return
	if not _rejected.is_empty() and _rejected.has(Vector4i(from.x, from.y, to.x, to.y)):
		return
	var total := int(distance[from]) + cost
	if previous.has(from):
		var incoming: Vector2i = from - previous[from]
		var outgoing := to - from
		if incoming.x * outgoing.x + incoming.y * outgoing.y <= 0:
			total += SHARP_TURN_COST
	if total >= int(distance.get(to, 2147483647)):
		return
	if _overlaps_flight(from, to, previous):
		return
	distance[to] = total
	previous[to] = from
	# Use the actual distance bound near the goal so a modest detour beats
	# an unnecessary climb. Bias only longer journeys toward the target.
	var remaining := _estimate(to, finish)
	var vertical := absi(_height(to) - _height(finish)) * ELEVATION_COST
	_push(to, total + remaining + maxi(0, remaining - LOCAL_DISTANCE * STEP_COST) + vertical, remaining)


func _assemble(start: Vector2i, finish: Vector2i, previous: Dictionary) -> Dictionary:
	var centers: Array[Vector2i] = [finish]
	while centers.back() != start:
		centers.append(previous[centers.back()])
	centers.reverse()
	var columns: Dictionary = _pad(start)["columns"].duplicate()
	for index in range(1, centers.size()):
		var a := centers[index - 1]
		var b := centers[index]
		var offset := b - a
		var distance := maxi(absi(offset.x), absi(offset.y))
		var segment: Dictionary
		if distance == 1:
			segment = _pad(b)
		else:
			segment = _flight(a, b, Vector2i(signi(offset.x), signi(offset.y)), distance - 2 * _radius - 1)
		if segment.is_empty():
			return {"error": "invalid_road_segment"}
		for point: Vector2i in segment["columns"]:
			var profile: Dictionary = segment["columns"][point]
			if columns.has(point) and columns[point] != profile:
				return {"error": "conflicting_road_surface", "conflict": Vector4i(a.x, a.y, b.x, b.y)}
			columns[point] = profile
	return {"centers": centers, "columns": columns}


# Soften bends within level runs only. Each span keeps its endpoints,
# including both ends of a ramp and the straight portal departure. Broad
# arcs break up long flat stretches without adding climbs or switchbacks.
func _smooth(centers: Array[Vector2i]) -> Dictionary:
	var result: Array[Vector2i] = [centers[0]]
	var first := 0
	while first < centers.size() - 1:
		var last := first
		while last + 1 < centers.size() and centers[last].distance_squared_to(centers[last + 1]) <= 2:
			if departures.has(centers[last]) or departures.has(centers[last + 1]):
				break
			last += 1
		var span := last - first
		if span >= 5:
			var curve := _curve(centers, first, last)
			if not curve.is_empty():
				result.append_array(curve)
			else:
				result.append_array(centers.slice(first + 1, last + 1))
		else:
			result.append_array(centers.slice(first + 1, last + 1))
		first = last + 1
		if first < centers.size():
			result.append(centers[first])
	if result == centers:
		return {}
	# Revalidate the entire surface, including possible self-intersections.
	var checked := _validate(result)
	return {} if checked.has("error") else checked


func _curve(centers: Array[Vector2i], first: int, last: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var start := centers[first]
	var height := _height(start)
	var span := last - first
	var normal := Vector2(centers[last] - start).normalized().orthogonal()
	var bend := minf(6.0, maxf(0.0, (span - 40) * 0.1))
	var waves := maxi(1, roundi(span / 82.0))
	var previous := start
	for i in range(first + 1, last + 1):
		var radius := mini(10, mini(i - first, last - i))
		var chord := (Vector2(centers[i - radius]) + Vector2(centers[i + radius])) * 0.5
		var target := Vector2(centers[i]).lerp(chord, 0.5)
		if bend > 0.0:
			var t := float(i - first) / span
			target += normal * bend * sin(t * PI * waves) * sin(t * PI)
		var point := Vector2i(target.round())
		if point == previous:
			continue
		if previous.distance_squared_to(point) > 2 or _height(point) != height or _pad(point).is_empty():
			return []
		result.append(point)
		previous = point
	return result


func _before(a: Array, b: Array) -> bool:
	return a[0] < b[0] or (a[0] == b[0] and (a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])))


func _push(point: Vector2i, priority: int, remaining: int) -> void:
	_sequence += 1
	var item: Array = [priority, remaining, _sequence, point]
	_heap.append(item)
	var index := _heap.size() - 1
	while index > 0:
		var parent := (index - 1) / 2
		if not _before(item, _heap[parent]):
			break
		_heap[index] = _heap[parent]
		index = parent
	_heap[index] = item


func _pop() -> Vector2i:
	var result: Vector2i = _heap[0][3]
	var last: Array = _heap.pop_back()
	if _heap.is_empty():
		return result
	var index := 0
	while index * 2 + 1 < _heap.size():
		var child := index * 2 + 1
		if child + 1 < _heap.size() and _before(_heap[child + 1], _heap[child]):
			child += 1
		if not _before(_heap[child], last):
			break
		_heap[index] = _heap[child]
		index = child
	_heap[index] = last
	return result
