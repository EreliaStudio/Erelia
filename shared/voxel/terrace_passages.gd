extends RefCounted

# A passage is a complete two-voxel-wide corridor, with three rising cells
# and two flat landings. Select at most one per global 12 x 12 planning tile.
# Entire footprints stay inside their tile, so adjacent plans cannot overlap.
const TILE := 12
const WIDTH := 2
const RISE := 3
const DIRECTIONS := [Vector2i.RIGHT, Vector2i(0, -1), Vector2i.LEFT, Vector2i(0, 1)]

var _base: Callable
var _reserved: Callable
var _seed: String
var _plans: Dictionary = {}


func configure(base: Callable, reserved: Callable, seed: String) -> void:
	_base = base
	_reserved = reserved
	_seed = seed
	_plans.clear()


func sample(x: int, z: int) -> Dictionary:
	var original: Dictionary = _base.call(x, z)
	if original["height"] == 0:
		return original
	var point := Vector2i(x, z)
	var tile := Vector2i(floori(float(x) / TILE), floori(float(z) / TILE))
	if not _plans.has(tile):
		_plans[tile] = _plan(tile)
	var changes: Dictionary = _plans[tile]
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


func _plan(tile: Vector2i) -> Dictionary:
	var origin := tile * TILE
	var winner: Dictionary = {}
	var priority := ""
	var style := (_seed + ":passage-style:" + str(tile)).sha256_text()
	var stair := style.substr(0, 1).hex_to_int() % 2 == 0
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
				var candidate := _candidate(start, orientation, origin, stair)
				if candidate.is_empty():
					continue
				var rank := (_seed + ":passage:" + str(start) + ":" + str(orientation)).sha256_text()
				if winner.is_empty() or rank < priority:
					winner = candidate
					priority = rank
	return winner
