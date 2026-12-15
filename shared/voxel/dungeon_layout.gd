extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Drop = preload("res://shared/voxel/dungeon_drop.gd")

# Room indices are non-negative. Gates and passages cannot receive a drop.
const PASSAGE := -1
var _occupied: Dictionary = {}
var _frontier: Array[Dictionary] = []
var _rooms: Array[Dictionary] = []
var _edges: Array[Dictionary] = []
var _graph: Dictionary = {}
var _bounds := Rect2i(0, 0, 1, 1)
var _rng := RandomNumberGenerator.new()


func plan(kit: Dictionary, seed: String) -> Dictionary:
	_rng.seed = (seed + ":graph").hash()
	_occupied[Vector3i.ZERO] = PASSAGE
	_frontier.append({"at": Vector2i.ZERO, "direction": Vector2i.RIGHT, "owner": -1, "level": 0})
	var normal_count: int = kit.count - int(kit.drop_to_end)
	for index in range(normal_count):
		var final: bool = index == kit.count - 1
		var choices: Array = kit.pool.duplicate()
		if final:
			choices = [kit.end]
		elif index < kit.sequence.size():
			choices = [kit.sequence[index]]
		else:
			var first := _rng.randi_range(0, choices.size() - 1)
			choices = choices.slice(first) + choices.slice(0, first)
		var best: Dictionary = {}
		for room in choices:
			best = _choose(room, final, index * kit.floors / normal_count)
			if not best.is_empty():
				break
		if best.is_empty():
			return {"error": "Cannot connect room %d to any free doorway." % (index + 1)}
		_add(best, final)
	var drops: Array[Dictionary] = []
	if kit.floor_drop or kit.drop_to_end:
		var drop := Drop.find(_rooms, _occupied, _frontier, kit.end if kit.drop_to_end else {})
		if drop.is_empty():
			return {"error": "No clear vertical passage to a landing."}
		_add_drop(drop)
		drops.append(drop)
	if _depths().size() != kit.count:
		return {"error": "Some rooms cannot be reached from the dungeon entrance."}
	var footprint: Dictionary = {}
	for cell: Vector3i in _occupied:
		footprint[Vector2i(cell.x, cell.z)] = true
	return {"rooms": _rooms, "edges": _edges, "graph": _graph, "bounds": _bounds, "footprint": footprint, "drops": drops}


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


func _choose(room: Dictionary, final: bool, level: int) -> Dictionary:
	var best: Dictionary = {}
	var distances := _depths()
	for link in _frontier:
		var direction: Vector2i = link.direction
		var rise: int = level - link.level
		if rise < 0 or rise > 1:
			continue
		var gap := 2 + rise
		var passage := _passage(link, rise)
		if passage.any(func(cell: Vector3i) -> bool: return _occupied.has(cell)):
			continue
		for door in room.doors:
			var turns := 0
			while Room.rotate(door.direction, turns) != -direction:
				turns += 1
			var origin: Vector2i = link.at + direction * gap - Room.rotate(door.at, turns)
			var bounds := _bounds
			var fits := true
			var stacked := 0
			for local: Vector3i in room.occupied:
				var cell := _cell(origin, level) + Prefab.rotate(local, turns)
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
			if final or rise == 1:
				score += 10000 * int(distances.get(link.owner, 0))
			elif link.owner >= 0:
				score += 250 * _rooms[link.owner].room.doors.size()
				score += 5000 * _shortcuts(room, origin, turns, link)
				if _rooms.size() <= 2 and link.owner == 0:
					score += 2000
					if (direction.y != 0) == (_rooms.size() == 1):
						score += 2000
			if best.is_empty() or score > best.score:
				best = {"room": room, "origin": origin, "turns": turns, "link": link, "door": door,
					"score": score, "bounds": bounds, "level": level}
	return best


func _shortcuts(room: Dictionary, origin: Vector2i, turns: int, link: Dictionary) -> int:
	for door in room.doors:
		var direction := Room.rotate(door.direction, turns)
		var opposite := origin + Room.rotate(door.at, turns) + direction * 2
		for other in _frontier:
			if other.level == link.level and not _occupied.has(_cell(opposite - direction, link.level)) and other.owner != link.owner and other.at == opposite and other.direction == -direction:
				return 1
	return 0


func _add(choice: Dictionary, final: bool) -> void:
	var index := _rooms.size()
	_graph[index] = []
	_bounds = choice.bounds
	_rooms.append({"level": choice.level, "origin": choice.origin, "room": choice.room, "turns": choice.turns, "used": {}})
	for local: Vector3i in choice.room.occupied:
		_occupied[_cell(choice.origin, choice.level) + Prefab.rotate(local, choice.turns)] = index
	_connect(index, choice.door.key, choice.link)
	if final:
		return
	for door in choice.room.doors:
		if door.key == choice.door.key:
			continue
		var at: Vector2i = choice.origin + Room.rotate(door.at, choice.turns)
		var direction := Room.rotate(door.direction, choice.turns)
		var match_link: Dictionary = {}
		for other in _frontier:
			if other.owner != index and other.level == choice.level and other.at == at + direction * 2 and other.direction == -direction and not other.owner in _graph[index] and not _occupied.has(_cell(at + direction, choice.level)):
				match_link = other
				break
		if match_link.is_empty():
			_frontier.append({"at": at, "direction": direction, "owner": index, "local": door.key, "level": choice.level})
		else:
			_connect(index, door.key, match_link)


func _connect(index: int, local: Vector2i, link: Dictionary) -> void:
	_frontier.erase(link)
	_rooms[index].used[local] = true
	if link.owner >= 0:
		_rooms[link.owner].used[link.local] = true
		_graph[index].append(link.owner)
		_graph[link.owner].append(index)
	var direction: Vector2i = link.direction
	var rise: int = _rooms[index].level - link.level
	for cell in _passage(link, rise):
		_occupied[cell] = PASSAGE
	_edges.append({"from": link.owner, "to": index, "at": link.at, "direction": direction,
		"level": link.level, "rise": rise})


func _add_drop(drop: Dictionary) -> void:
	_rooms[drop.from]["opening"] = drop.tile
	for y in range(drop.bottom.y + 1, drop.top.y):
		_occupied[Vector3i(drop.top.x, y, drop.top.z)] = PASSAGE
	if drop.has("end"):
		var index := _rooms.size()
		_rooms.append(drop.end)
		_graph[index] = []
		_occupied[_cell(drop.end.origin, drop.end.level)] = index
		_bounds = _bounds.merge(Rect2i(drop.end.origin, Vector2i.ONE))
	if not drop.exits.is_empty():
		_occupied[drop.bottom] = PASSAGE
		for exit in drop.exits:
			_rooms[exit.owner].used[exit.local] = true
			for other in drop.exits:
				if other.owner != exit.owner and other.owner not in _graph[exit.owner]:
					_graph[exit.owner].append(other.owner)
	# Only the descent is directed. Walking across a landing remains reversible.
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
