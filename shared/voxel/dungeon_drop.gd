extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")


# Trace from each clear rim until the first obstruction. A landing can be
# a room, a junction of unused doors, or the only approach to the last room.
static func find(rooms: Array[Dictionary], occupied: Dictionary, frontier: Array[Dictionary], end: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	var score := 0
	for index in range(rooms.size()):
		var source := rooms[index]
		if source.level == 0 or not source.room.clear_rim or (end.is_empty() and index == rooms.size() - 1):
			continue
		for tile: Vector2i in source.room.footprint:
			if tile == Vector2i.ZERO and source.room.footprint.size() > 1:
				continue
			var p: Vector2i = source.origin + Room.rotate(tile, source.turns)
			var top := Vector3i(p.x, source.level, p.y)
			for y in range(source.level - 1, -1, -1):
				var bottom := Vector3i(p.x, y, p.y)
				var landing: Dictionary = {}
				if occupied.has(bottom):
					var owner: int = occupied[bottom]
					if end.is_empty() and owner >= 0 and rooms[owner].room.clear_landing:
						landing = {"targets": [owner], "exits": []}
				elif end.is_empty():
					landing = _junction(p, y, frontier)
				else:
					landing = _end(p, y, end, rooms.size(), occupied)
				if not landing.is_empty():
					var rank: int = (top.y - y) * 8 + (5 if landing.exits.is_empty() else landing.exits.size())
					if rank > score:
						score = rank
						best = landing
						best.merge({"from": index, "tile": tile, "top": top, "bottom": bottom})
				if occupied.has(bottom):
					break
	return best


static func _junction(at: Vector2i, level: int, frontier: Array[Dictionary]) -> Dictionary:
	var exits: Array[Dictionary] = []
	var targets: Array[int] = []
	for link in frontier:
		if link.owner < 0 or link.level != level or link.at + link.direction != at:
			continue
		exits.append(link)
		if link.owner not in targets:
			targets.append(link.owner)
	return {} if exits.is_empty() else {"targets": targets, "exits": exits}


static func _end(at: Vector2i, level: int, room: Dictionary, index: int, occupied: Dictionary) -> Dictionary:
	if room.occupied.size() != 1:
		return {}
	var door: Dictionary = room.doors.front()
	for turns in range(4):
		var direction := Room.rotate(door.direction, turns)
		var origin := at - direction
		if occupied.has(Vector3i(origin.x, level, origin.y)):
			continue
		var entry := {"room": room, "origin": origin, "level": level, "turns": turns, "used": {}}
		var exit := {"owner": index, "direction": direction, "local": door.key}
		return {"targets": [index], "exits": [exit], "end": entry}
	return {}
