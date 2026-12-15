extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")

var _occupied: Dictionary = {}
var _frontier: Array[Dictionary] = []
var _rooms: Array[Dictionary] = []
var _edges: Array[Dictionary] = []
var _graph: Dictionary = {}
var _bounds := Rect2i(0, 0, 1, 1)
var _rng := RandomNumberGenerator.new()


func plan(kit: Dictionary, seed: String) -> Dictionary:
	_rng.seed = (seed + ":graph").hash()
	_occupied[Vector2i.ZERO] = true
	_frontier.append({"at": Vector2i.ZERO, "direction": Vector2i.RIGHT, "owner": -1, "level": 0})
	for index in range(kit.count):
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
			best = _choose(room, final, index * kit.floors / kit.count)
			if not best.is_empty():
				break
		if best.is_empty():
			return {"error": "Cannot connect room %d to any free doorway." % (index + 1)}
		_add(best, final)
	return {"rooms": _rooms, "edges": _edges, "graph": _graph, "bounds": _bounds, "occupied": _occupied}


func _choose(room: Dictionary, final: bool, level: int) -> Dictionary:
	var best: Dictionary = {}
	var distances := _depths()
	for link in _frontier:
		var direction: Vector2i = link.direction
		var rise: int = level - link.level
		if rise < 0 or rise > 1 or _occupied.has(link.at + direction):
			continue
		var gap := 2 + rise
		if rise == 1 and _occupied.has(link.at + direction * 2):
			continue
		for door in room.doors:
			var turns := 0
			while Room.rotate(door.direction, turns) != -direction:
				turns += 1
			var origin: Vector2i = link.at + direction * gap - Room.rotate(door.at, turns)
			var bounds := _bounds
			var fits := true
			for point: Vector2i in room.footprint:
				var p := origin + Room.rotate(point, turns)
				if _occupied.has(p) or p == link.at + direction or (rise == 1 and p == link.at + direction * 2):
					fits = false
					break
				bounds = bounds.merge(Rect2i(p, Vector2i.ONE))
			if not fits:
				continue
			# Prefer a local connection, then a loop or a branch from a hub.
			var score := _rng.randi_range(0, 999) - rise * 1000000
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
			if other.level == link.level and not _occupied.has(opposite - direction) and other.owner != link.owner and other.at == opposite and other.direction == -direction:
				return 1
	return 0


func _add(choice: Dictionary, final: bool) -> void:
	var index := _rooms.size()
	_graph[index] = []
	_bounds = choice.bounds
	_rooms.append({"level": choice.level, "origin": choice.origin, "room": choice.room, "turns": choice.turns, "used": {}})
	for point: Vector2i in choice.room.footprint:
		_occupied[choice.origin + Room.rotate(point, choice.turns)] = true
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
			if other.owner != index and other.level == choice.level and other.at == at + direction * 2 and other.direction == -direction and not other.owner in _graph[index] and not _occupied.has(at + direction):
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
	for row in range(1, 2 + rise):
		_occupied[link.at + direction * row] = true
	_edges.append({"from": link.owner, "to": index, "at": link.at, "direction": direction,
		"level": link.level, "rise": rise})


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
