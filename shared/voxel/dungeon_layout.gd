extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Drop = preload("res://shared/voxel/dungeon_drop.gd")

# Room indices are non-negative. Gates and passages cannot receive a drop.
const PASSAGE := -1
const DETOUR_STEPS := 6
const DETOUR_BUDGET := 256
var _occupied: Dictionary = {}
var _frontier: Array[Dictionary] = []
var _rooms: Array[Dictionary] = []
var _edges: Array[Dictionary] = []
var _graph: Dictionary = {}
var _bounds := Rect2i(0, 0, 1, 1)
var _rng := RandomNumberGenerator.new()
var _junctions := false


func plan(kit: Dictionary, seed: String) -> Dictionary:
	var result: Dictionary = {}
	for attempt in range(8):
		var attempt_seed := seed if attempt == 0 else seed + ":layout-retry:" + str(attempt)
		result = _plan_once(kit, attempt_seed)
		if not result.has("error"):
			return result
	return {"error": "Exhausted 8 deterministic layout attempts: " + str(result.get("error", ""))}


func _plan_once(kit: Dictionary, seed: String) -> Dictionary:
	_occupied = {}
	_frontier = []
	_rooms = []
	_edges = []
	_graph = {}
	_bounds = Rect2i(0, 0, 1, 1)
	_junctions = kit.get("junctions", false)
	_rng.seed = (seed + ":graph").hash()
	_occupied[Vector3i.ZERO] = PASSAGE
	_frontier.append({"at": Vector2i.ZERO, "direction": Vector2i.RIGHT, "owner": -1, "level": 0})
	var normal_count: int = kit.count
	var required: Array = kit.get("required", []).duplicate()
	var flexible := not required.is_empty()
	var entrance: Array = kit.get("entrance", [])
	var entrance_count := int(not entrance.is_empty())
	var filler_left: int = normal_count - kit.sequence.size() - required.size() - 1 - entrance_count
	if filler_left < 0:
		return {"error": "Too many required dungeon slots."}
	for index in range(normal_count):
		var final: bool = index == kit.count - 1
		var level := index * int(kit.floors) / normal_count
		var slot := "filler"
		var best: Dictionary = {}
		if final:
			if not required.is_empty():
				return {"error": "Mandatory dungeon rooms were not placed."}
			slot = "end"
			best = _choose_variants(kit.get("end_pool", [kit.end]), true, level, false)
		elif index == 0 and entrance_count:
			slot = "entrance"
			best = _choose_variants(entrance, false, level, true)
		elif index - entrance_count < kit.sequence.size():
			slot = "sequence"
			best = _choose_variants([kit.sequence[index - entrance_count]], false, level, false)
		else:
			# Mandatory slots are quotas, not a forced order. If a chest
			# room would terminate the last frontier, place a branching
			# mandatory room or a filler hub before trying it again.
			for i in range(required.size()):
				var mandatory: Dictionary = required[i]
				best = _choose_variants(mandatory.variants, false, level, true)
				if not best.is_empty():
					slot = mandatory.id
					required.remove_at(i)
					break
			if best.is_empty() and filler_left > 0:
				best = _choose_variants(kit.pool, false, level, flexible, true)
				filler_left -= 1
		if best.is_empty():
			return {"error": "Cannot connect room %d (%s); remaining mandatory slots: %d." % [index + 1, slot, required.size()]}
		_add(best, final)
		_rooms.back()["slot"] = slot

	var drops := Drop.find_all(_rooms, _occupied)
	for drop in drops:
		_add_drop(drop)
	if _depths().size() != kit.count:
		return {"error": "Some rooms cannot be reached from the dungeon entrance."}
	var footprint: Dictionary = {}
	for cell: Vector3i in _occupied:
		var tile := Vector2i(cell.x, cell.z)
		footprint[tile] = true
		_bounds = _bounds.merge(Rect2i(tile, Vector2i.ONE))
	return {"decoration": kit.get("decoration", {}), "octotiles": kit.get("octotiles", {}), "seed": seed, "rooms": _rooms, "edges": _edges, "graph": _graph, "bounds": _bounds, "footprint": footprint, "occupied": _occupied.duplicate(), "drops": drops}


func _choose_variants(pool: Array, final: bool, level: int, preserve_frontier: bool, shuffle_single: bool = false) -> Dictionary:
	if pool.is_empty():
		return {}
	var choices := pool.duplicate()
	if choices.size() > 1 or shuffle_single:
		var first := _rng.randi_range(0, choices.size() - 1)
		choices = choices.slice(first) + choices.slice(0, first)
	var generated: Array = []
	for room in choices:
		if room.has("composite_variants"):
			var variants: Array = room.composite_variants
			var start := _rng.randi_range(0, variants.size() - 1)
			generated.append_array(variants.slice(start) + variants.slice(0, start))
		elif room.has("procedural"):
			# Try several deterministic shapes from the same required slot
			# before falling back to another room variant or a detour.
			for attempt in range(3):
				var instance := Room.generate(room, str(_rng.randi()) + ":" + str(attempt))
				if not instance.has("error"):
					generated.append(instance)
		else:
			generated.append(room)
	choices = generated
	for detour in [false, true]:
		for room in choices:
			if preserve_frontier and _frontier.size() == 1 and room.doors.size() < 2:
				continue
			var result := _detour(room, final, level) if detour else _choose(room, final, level)
			if not result.is_empty():
				return result
	return {}


static func _cell(tile: Vector2i, level: int) -> Vector3i:
	return Vector3i(tile.x, level, tile.y)


# Both flights must be clear at both heights, including headroom above the steps.
static func _passage(link: Dictionary, rise: int) -> Array[Vector3i]:
	var cells: Array[Vector3i] = []
	for row in range(1, 2 + rise):
		var tile: Vector2i = link.at + link.direction * row
		cells.append(_cell(tile, link.level))
		if rise:
			cells.append(_cell(tile, link.level + 1))
	return cells


func _choose(room: Dictionary, final: bool, level: int, links: Array = []) -> Dictionary:
	var best: Dictionary = {}
	var distances := _depths()
	for link in (_frontier if links.is_empty() else links):
		var direction: Vector2i = link.direction
		var rise: int = level - link.level
		if rise < 0 or rise > 1:
			continue
		var gap := 2 + rise
		var passage := _passage(link, rise)
		if passage.any(func(cell: Vector3i) -> bool: return _occupied.has(cell)):
			continue
		for door in room.doors:
			if not door.get("entry", true):
				continue
			var base_level := level - int(door.get("level", 0))
			var turns := 0
			while Room.rotate(door.direction, turns) != -direction:
				turns += 1
			var origin: Vector2i = link.at + direction * gap - Room.rotate(door.at, turns)
			var bounds := _bounds
			var fits := true
			var stacked := 0
			for local: Vector3i in room.occupied:
				var cell := _cell(origin, base_level) + Prefab.rotate(local, turns)
				var p := Vector2i(cell.x, cell.z)
				if _occupied.has(cell) or cell in passage:
					fits = false
					break
				if _occupied.get(cell + Vector3i.DOWN, PASSAGE) != PASSAGE:
					stacked += 1
				bounds = bounds.merge(Rect2i(p, Vector2i.ONE))
			if not fits:
				continue
			# Prefer a local connection, then a loop or a branch from a hub.
			var score := _rng.randi_range(0, 999) - rise * 1000000
			score += mini(stacked, 4) * 1500
			score -= (bounds.get_area() - _bounds.get_area()) * 20
			if link.get("corridor", false):
				score += 250
			if final or rise == 1:
				score += 10000 * int(distances.get(link.owner, 0))
			elif link.owner >= 0:
				score += 250 * _rooms[link.owner].room.doors.size()
				score += 5000 * _shortcuts(room, origin, turns, base_level, link)
				if _rooms.size() <= 2 and link.owner == 0:
					score += 2000
					if (direction.y != 0) == (_rooms.size() == 1):
						score += 2000
			if best.is_empty() or score > best.score:
				best = {"room": room, "origin": origin, "turns": turns, "link": link, "door": door,
					"score": score, "bounds": bounds, "level": base_level, "socket_level": level}
	return best


# Direct links remain preferred for existing layouts. If all authored
# variants fail, extend a real frontier with a bounded path of unoccupied
# units and try placing the room at the new virtual doorway.
func _detour(room: Dictionary, final: bool, level: int) -> Dictionary:
	var attempts := 0
	var queue: Array[Dictionary] = []
	for link in _frontier:
		var rise: int = level - link.level
		if rise < 0 or rise > 1:
			continue
		var first: Vector2i = link.at + link.direction
		if not _occupied.has(_cell(first, link.level)):
			queue.append({"base": link, "path": [first], "arrival": link.direction})
	var cursor := 0
	while cursor < queue.size() and attempts < DETOUR_BUDGET:
		var state := queue[cursor]
		cursor += 1
		var base: Dictionary = state.base
		var path: Array = state.path
		var at: Vector2i = path.back()
		for direction: Vector2i in Room.DIRECTIONS.values():
			if direction == -state.arrival:
				continue
			var next := at + direction
			if next in path or _occupied.has(_cell(next, base.level)):
				continue
			attempts += 1
			var link := base.duplicate()
			link.at = at
			link.direction = direction
			link["base"] = base
			link["prefix"] = path
			for tile: Vector2i in path:
				_occupied[_cell(tile, base.level)] = PASSAGE
			var choice := _choose(room, final, level, [link])
			for tile: Vector2i in path:
				_occupied.erase(_cell(tile, base.level))
			if not choice.is_empty():
				return choice
			if attempts >= DETOUR_BUDGET:
				break
			if path.size() < DETOUR_STEPS:
				var extended := path.duplicate()
				extended.append(next)
				queue.append({"base": base, "path": extended, "arrival": direction})
	return {}


func _shortcuts(room: Dictionary, origin: Vector2i, turns: int, base_level: int, link: Dictionary) -> int:
	for door in room.doors:
		var direction := Room.rotate(door.direction, turns)
		var opposite := origin + Room.rotate(door.at, turns) + direction * 2
		for other in _frontier:
			if other.level == base_level + int(door.get("level", 0)) and not _occupied.has(_cell(opposite - direction, other.level)) and other.owner != link.owner and other.at == opposite and other.direction == -direction:
				return 1
	return 0


func _add(choice: Dictionary, final: bool) -> void:
	var index := _rooms.size()
	_graph[index] = []
	_bounds = choice.bounds
	_rooms.append({"level": choice.level, "origin": choice.origin, "room": choice.room, "turns": choice.turns, "used": {}})
	for local: Vector3i in choice.room.occupied:
		_occupied[_cell(choice.origin, choice.level) + Prefab.rotate(local, choice.turns)] = index
	_connect(index, choice.door.key, choice.link, choice.socket_level)
	if final:
		return
	for door in choice.room.doors:
		if door.key == choice.door.key:
			continue
		var at: Vector2i = choice.origin + Room.rotate(door.at, choice.turns)
		var direction := Room.rotate(door.direction, choice.turns)
		var socket_level := int(choice.level) + int(door.get("level", 0))
		var match_link: Dictionary = {}
		for other in _frontier:
			if other.owner != index and other.level == socket_level and other.at == at + direction * 2 and other.direction == -direction and not other.owner in _graph[index] and not _occupied.has(_cell(at + direction, socket_level)):
				match_link = other
				break
		if match_link.is_empty():
			_frontier.append({"at": at, "direction": direction, "owner": index, "local": door.key, "level": socket_level})
		else:
			_connect(index, door.key, match_link, socket_level)


func _connect(index: int, local: Variant, link: Dictionary, socket_level: int) -> void:
	var base: Dictionary = link.get("base", link)
	_frontier.erase(base)
	for tile: Vector2i in link.get("prefix", []):
		_occupied[_cell(tile, link.level)] = PASSAGE
	_rooms[index].used[local] = true
	if link.owner >= 0:
		if not base.get("corridor", false):
			_rooms[link.owner].used[base.local] = true
		_graph[index].append(link.owner)
		_graph[link.owner].append(index)
	var direction: Vector2i = link.direction
	var rise: int = socket_level - link.level
	for cell in _passage(link, rise):
		_occupied[cell] = PASSAGE
	_edges.append({"from": link.owner, "to": index, "at": link.at, "direction": direction,
		"level": link.level, "rise": rise, "prefix": link.get("prefix", []), "source": base.at, "corridor_source": base.get("corridor", false)})
	if _junctions:
		var path: Array = [base.at] + link.get("prefix", [])
		# Prefixes are always flat. The final straight cell is reusable only
		# when it is not a two-level reserved stair flight.
		path.append(link.at + direction)
		if rise == 0:
			path.append(link.at + direction * 2)
		for i in range(1, path.size() - 1):
			var at: Vector2i = path[i]
			var previous: Vector2i = path[i - 1] - at
			var next: Vector2i = path[i + 1] - at
			for side: Vector2i in Room.DIRECTIONS.values():
				if side == previous or side == next or _occupied.has(_cell(at + side, link.level)):
					continue
				_frontier.append({"at": at, "direction": side, "owner": index, "level": link.level, "corridor": true})


func _add_drop(drop: Dictionary) -> void:
	var openings: Dictionary = _rooms[drop.from].get("openings", {})
	openings[drop.tile] = true
	_rooms[drop.from]["openings"] = openings
	for y in range(drop.bottom.y + 1, drop.top.y):
		_occupied[Vector3i(drop.top.x, y, drop.top.z)] = PASSAGE
	for target in drop.targets:
		if target not in _graph[drop.from]:
			_graph[drop.from].append(target)


func _depths() -> Dictionary:
	if _graph.is_empty():
		return {}
	var queue := [0]
	var result := {0: 0}
	var cursor := 0
	while cursor < queue.size():
		var id: int = queue[cursor]
		cursor += 1
		for other in _graph[id]:
			if not result.has(other):
				result[other] = result[id] + 1
				queue.append(other)
	return result
