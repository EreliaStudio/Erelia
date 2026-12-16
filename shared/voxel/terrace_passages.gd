extends RefCounted

# Natural passages are two-wide, 45-degree slopes. Short crossings stay
# in 12-cell tiles; long contour ramps stay in aligned 36-cell macro tiles.
# Both include protected landings. Long ramps reserve their footprint first.
const TILE := 12
const WIDTH := 2
const RISE := 3
const LONG_TILE := 36
const DIRECTIONS := [Vector2i.RIGHT, Vector2i(0, -1), Vector2i.LEFT, Vector2i(0, 1)]

var _shared: PlanCache
var _base: Callable
var _reserved: Callable
var _seed: String
var _plans: Dictionary = {}
var _long_plans: Dictionary = {}


# A terrain shares only completed, immutable planning decisions. Noise
# resources, raw column samples and in-progress searches stay worker-local.
# Duplicate misses may compute in parallel. Never lock during a search.
class PlanCache:
	const CAPACITY := 512
	var _mutex := Mutex.new()
	var _entries: Dictionary[Vector3i, Dictionary] = {}
	var _keys: Array[Vector3i] = []
	var _next := 0

	func resolve(key: Vector3i, build: Callable) -> Dictionary:
		_mutex.lock()
		if _entries.has(key):
			var found := _entries[key]
			_mutex.unlock()
			return found
		_mutex.unlock()
		var result: Dictionary = build.call()
		_mutex.lock()
		if not _entries.has(key):
			if _keys.size() < CAPACITY:
				_keys.append(key)
			else:
				_entries.erase(_keys[_next])
				_keys[_next] = key
				_next = (_next + 1) % CAPACITY
			_entries[key] = result
		_mutex.unlock()
		return result


func configure(base: Callable, reserved: Callable, seed: String, shared: PlanCache = null) -> void:
	_shared = shared
	_base = base
	_reserved = reserved
	_seed = seed
	_plans.clear()
	_long_plans.clear()


func sample(x: int, z: int) -> Dictionary:
	var original: Dictionary = _base.call(x, z)
	if original["height"] == 0:
		return original
	var point := Vector2i(x, z)
	var tile := Vector2i(floori(float(x) / TILE), floori(float(z) / TILE))
	var macro := Vector2i(floori(float(x) / LONG_TILE), floori(float(z) / LONG_TILE))
	if not _long_plans.has(macro):
		_long_plans[macro] = _plan_long(macro) if _shared == null else _shared.resolve(
			Vector3i(macro.x, LONG_TILE, macro.y), _plan_long.bind(macro))
	var changes: Dictionary = _long_plans[macro]
	if not changes.has(point):
		if not _plans.has(tile):
			_plans[tile] = _plan(tile, changes) if _shared == null else _shared.resolve(
				Vector3i(tile.x, TILE, tile.y), _plan.bind(tile, changes))
		changes = _plans[tile]
	if not changes.has(point):
		return original
	var result := original.duplicate()
	result.merge(changes[point], true)
	return result


func _inside(point: Vector2i, origin: Vector2i) -> bool:
	var local := point - origin
	return local.x >= 0 and local.y >= 0 and local.x < TILE and local.y < TILE


# The lower landing is untouched. The first rising cell sits on the lower
# plateau; the next two occupy the original cliff. The final landing is
# untouched on the upper plateau. All rising cells require solid support.
func _candidate(start: Vector2i, orientation: int, origin: Vector2i, stair: bool) -> Dictionary:
	var direction: Vector2i = DIRECTIONS[orientation]
	var lateral := Vector2i(-direction.y, direction.x)
	var lower: Dictionary = _base.call(start.x, start.y)
	var low := int(lower["height"])
	if low <= 0:
		return {}
	var high := low + RISE
	var result: Dictionary = {}
	for distance in range(RISE + 2):
		for width in range(WIDTH):
			var point := start + direction * distance + lateral * width
			if not _inside(point, origin) or _reserved.call(point.x, point.y):
				return {}
			var column: Dictionary = _base.call(point.x, point.y)
			if int(column["height"]) != (low if distance <= 1 else high):
				return {}
			if distance > 0 and distance <= RISE:
				if int(column["bottom"]) > low + distance - 2:
					return {}
				result[point] = {"height": low + distance, "passage": true,
					"transition": "stair" if stair else "slope", "orientation": orientation}
			else:
				result[point] = {"passage": true}
	return result


func _plan(tile: Vector2i, occupied: Dictionary = {}) -> Dictionary:
	var origin := tile * TILE
	var winner: Dictionary = {}
	var priority := ""
	for z in range(TILE):
		for x in range(TILE):
			var start := origin + Vector2i(x, z)
			var lower: Dictionary = _base.call(start.x, start.y)
			if int(lower["height"]) <= 0 or _reserved.call(start.x, start.y):
				continue
			for orientation in range(4):
				var direction: Vector2i = DIRECTIONS[orientation]
				var first := start + direction
				var next := first + direction
				if int(_base.call(first.x, first.y)["height"]) != int(lower["height"]) or int(_base.call(next.x, next.y)["height"]) != int(lower["height"]) + RISE:
					continue
				var candidate := _candidate(start, orientation, origin, false)
				if candidate.is_empty() or _overlaps(candidate, occupied):
					continue
				var rank := (_seed + ":passage:" + str(start) + ":" + str(orientation)).sha256_text()
				if winner.is_empty() or rank < priority:
					winner = candidate
					priority = rank
	return winner


func _overlaps(first: Dictionary, second: Dictionary) -> bool:
	for point in first:
		if second.has(point):
			return true
	return false


# The two ramp lanes straddle the cliff: one cuts into the upper
# terrace, the other fills above the lower terrace. The ramp runs along
# the contour, not straight into the high wall. Side exits connect
# the flat start to the low terrace and the flat end to the high one.
func _long_candidate(start: Vector2i, orientation: int, uphill_side: Vector2i, region: Rect2i) -> Dictionary:
	var direction: Vector2i = DIRECTIONS[orientation]
	if uphill_side != Vector2i(-direction.y, direction.x) and uphill_side != Vector2i(direction.y, -direction.x):
		return {}
	var low := int(_base.call(start.x, start.y)["height"])
	var other := start + uphill_side
	var high := int(_base.call(other.x, other.y)["height"])
	var rise := high - low
	if low <= 0 or rise <= RISE or rise % RISE != 0 or rise + 4 > LONG_TILE:
		return {}
	var result: Dictionary = {}
	for distance in range(rise + 4):
		var lower := start + direction * distance
		var rising := distance >= 2 and distance < rise + 2
		var height := low + clampi(distance - 1, 0, rise)
		for lane in range(WIDTH):
			var point := lower + uphill_side * lane
			if not region.has_point(point) or _reserved.call(point.x, point.y):
				return {}
			var column: Dictionary = _base.call(point.x, point.y)
			if int(column["height"]) != (low if lane == 0 else high):
				return {}
			# Preserve at least one full solid voxel below the slope.
			if int(column["bottom"]) > height - (2 if rising else 1):
				return {}
			var profile := {"height": height, "passage": true}
			if rising:
				profile["transition"] = "slope"
				profile["orientation"] = orientation
			result[point] = profile
		if not rising:
			var exit_point := lower - uphill_side if distance < 2 else lower + uphill_side * WIDTH
			if not region.has_point(exit_point) or _reserved.call(exit_point.x, exit_point.y):
				return {}
			if int(_base.call(exit_point.x, exit_point.y)["height"]) != height:
				return {}
			result[exit_point] = {"passage": true}
	return result


func _plan_long(tile: Vector2i) -> Dictionary:
	var region := Rect2i(tile * LONG_TILE, Vector2i(LONG_TILE, LONG_TILE))
	var winner: Dictionary = {}
	var priority := ""
	for z in range(region.position.y, region.end.y):
		for x in range(region.position.x, region.end.x):
			var point := Vector2i(x, z)
			var low := int(_base.call(x, z)["height"])
			if low <= 0 or _reserved.call(x, z):
				continue
			for uphill_side: Vector2i in DIRECTIONS:
				var upper := point + uphill_side
				if not region.has_point(upper):
					continue
				var rise := int(_base.call(upper.x, upper.y)["height"]) - low
				if rise <= RISE or rise % RISE != 0 or rise + 4 > LONG_TILE:
					continue
				for direction: Vector2i in [Vector2i(-uphill_side.y, uphill_side.x), Vector2i(uphill_side.y, -uphill_side.x)]:
					var end := point + direction * (rise + 3)
					if not region.has_point(end) or not region.has_point(end + uphill_side * WIDTH):
						continue
					var orientation := DIRECTIONS.find(direction)
					var rank := (_seed + ":long-passage:" + str(point) + ":" + str(direction) + ":" + str(uphill_side)).sha256_text()
					if not winner.is_empty() and rank >= priority:
						continue
					var candidate := _long_candidate(point, orientation, uphill_side, region)
					if candidate.is_empty():
						continue
					winner = candidate
					priority = rank
	return winner
