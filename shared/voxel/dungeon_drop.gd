extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")


# Collect directed connections between existing rooms. The first occupied
# module below an opening must be a clear landing, not a passage or shaft.
static func find_all(rooms: Array[Dictionary], occupied: Dictionary) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	var minimum := 0
	for cell: Vector3i in occupied:
		minimum = mini(minimum, cell.y)
	for index in range(rooms.size() - 1):
		var source := rooms[index]
		if not source.room.clear_rim:
			continue
		for local: Vector3i in source.room.occupied:
			if not Room.permits_drop(source.room, local, Vector3i.DOWN):
				continue
			var top := Vector3i(source.origin.x, source.level, source.origin.y) + Room.Prefab.rotate(local, source.turns)
			for y in range(top.y - 1, minimum - 1, -1):
				var bottom := Vector3i(top.x, y, top.z)
				if not occupied.has(bottom):
					continue
				var owner: int = occupied[bottom]
				if owner >= 0 and owner != index and rooms[owner].room.clear_landing:
					var target := rooms[owner]
					var landing := Room.Prefab.rotate(bottom - Vector3i(target.origin.x, target.level, target.origin.y), -target.turns)
					# Don't land on an existing internal opening.
					if Room.permits_drop(target.room, landing, Vector3i.UP) and not target.room.get("volume", {}).has(landing + Vector3i.DOWN):
						var tile: Variant = local if source.room.has("volume") else Vector2i(local.x, local.z)
						candidates.append({"from": index, "tile": tile, "top": top, "bottom": bottom, "targets": [owner], "exits": []})
				break
	# Prefer longer drops when a landing would otherwise become an opening.
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var span_a: int = a.top.y - a.bottom.y
		var span_b: int = b.top.y - b.bottom.y
		if span_a != span_b:
			return span_a > span_b
		if a.top.x != b.top.x:
			return a.top.x < b.top.x
		if a.top.z != b.top.z:
			return a.top.z < b.top.z
		return a.top.y > b.top.y)
	var reserved: Dictionary = {}
	var result: Array[Dictionary] = []
	for candidate in candidates:
		var clear := true
		for y in range(candidate.bottom.y, candidate.top.y + 1):
			if reserved.has(Vector3i(candidate.top.x, y, candidate.top.z)):
				clear = false
				break
		if not clear:
			continue
		for y in range(candidate.bottom.y, candidate.top.y + 1):
			reserved[Vector3i(candidate.top.x, y, candidate.top.z)] = true
		result.append(candidate)
	return result
