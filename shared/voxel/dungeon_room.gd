extends RefCounted

const Prefab = preload("res://shared/voxel/prefab.gd")
const DIRECTIONS := {"west": Vector2i.LEFT, "east": Vector2i.RIGHT, "north": Vector2i.UP, "south": Vector2i.DOWN}
const SIDE := 7
const HALF := 3


# A standalone authored room is one unit. Composite rooms use a shared
# floor tile and an explicit, connected set of unit coordinates.
static func read(asset: Dictionary, group: Dictionary = {}) -> Dictionary:
	if asset.is_empty() or Prefab.coordinate(asset.size) != Vector3i.ONE * SIDE or Prefab.coordinate(asset.anchor) != Vector3i(3, 1, 3):
		return {"error": "A dungeon unit must be 7 x 7 x 7 with anchor [3,1,3]."}
	var floor_cells := 0
	var clear_rim := true
	var clear_landing := true
	for cell in asset.cells:
		if cell.position[1] == 0 and cell.voxel != Prefab.AIR:
			floor_cells += 1
		elif cell.voxel != Prefab.AIR:
			var p := Prefab.coordinate(cell.position)
			var radius := maxi(absi(p.x - HALF), absi(p.z - HALF))
			clear_landing = clear_landing and radius > 1
			clear_rim = clear_rim and radius > 2
	if floor_cells != SIDE * SIDE:
		return {"error": "A dungeon unit must have a complete floor."}
	var units: Dictionary = {}
	var sockets: Array = []
	if group.is_empty():
		units[Vector2i.ZERO] = true
		for key: String in asset.get("markers", {}):
			if not DIRECTIONS.has(key):
				continue
			var d: Vector2i = DIRECTIONS[key]
			if Prefab.coordinate(asset.markers[key]) != Vector3i(3 + HALF * d.x, 1, 3 + HALF * d.y):
				return {"error": "Uncentered dungeon doorway in " + asset.id}
			sockets.append([0, 0, key])
	else:
		if not group.get("units") is Array or not group.get("doors") is Array:
			return {"error": "Expected units and doors."}
		for pair in group.units:
			if not _point(pair, 2):
				return {"error": "Invalid room unit coordinates."}
			var point := Vector2i(pair[0], pair[1])
			if units.has(point):
				return {"error": "Duplicate room unit."}
			units[point] = true
		if not _connected(units):
			return {"error": "Room units must connect to [0,0] along shared edges."}
		sockets = group.doors
	var doors: Array[Dictionary] = []
	var claimed: Dictionary = {}
	for socket in sockets:
		if not _point(socket, 3) or not DIRECTIONS.has(socket[2]):
			return {"error": "Invalid room door."}
		var at := Vector2i(socket[0], socket[1])
		var direction: Vector2i = DIRECTIONS[socket[2]]
		var key := at * SIDE + direction * HALF
		if claimed.has(key) or not units.has(at) or units.has(at + direction):
			return {"error": "Each door must occupy a unique exposed unit edge."}
		claimed[key] = true
		doors.append({"at": at, "direction": direction, "key": key})
	if doors.is_empty():
		return {"error": "No doorways in " + asset.id}
	var occupied: Array[Vector3i] = []
	for tile: Vector2i in units:
		occupied.append(Vector3i(tile.x, 0, tile.y))
	if group.has("occupied_cells"):
		var saved: Variant = group.occupied_cells
		if not saved is Array or saved.size() != occupied.size():
			return {"error": "Stale room occupancy."}
		for i in range(occupied.size()):
			if not Prefab._vector(saved[i], -65536, 65536) or Prefab.coordinate(saved[i]) != occupied[i]:
				return {"error": "Stale room occupancy."}
	return {"id": group.get("id", asset.id), "asset": asset, "doors": doors, "footprint": units,
		"occupied": occupied, "compound": not group.is_empty(), "clear_rim": clear_rim, "clear_landing": clear_landing}


static func _point(value: Variant, length: int) -> bool:
	if not value is Array or value.size() != length:
		return false
	for i in range(2):
		if not Prefab._integer(value[i], -65536, 65536):
			return false
	return true


static func _connected(units: Dictionary) -> bool:
	if not units.has(Vector2i.ZERO):
		return false
	var seen := {Vector2i.ZERO: true}
	var queue: Array[Vector2i] = [Vector2i.ZERO]
	while not queue.is_empty():
		var point: Vector2i = queue.pop_back()
		for direction: Vector2i in DIRECTIONS.values():
			var next := point + direction
			if units.has(next) and not seen.has(next):
				seen[next] = true
				queue.append(next)
	return seen.size() == units.size()


static func rotate(point: Vector2i, turns: int) -> Vector2i:
	var p := Prefab.rotate(Vector3i(point.x, 0, point.y), turns)
	return Vector2i(p.x, p.z)


# Build only exposed walls. Adjacent units of the same room share an
# uninterrupted floor. A corridor opens exactly its two matched sockets.
static func fit(room: Dictionary, tile: Vector2i, used: Dictionary, opening: bool = false) -> Dictionary:
	var asset: Dictionary = room.asset.duplicate(false)
	var cells: Dictionary = {}
	for cell in asset.cells:
		cells[Prefab.coordinate(cell.position)] = cell
	for direction: Vector2i in DIRECTIONS.values():
		if room.footprint.has(tile + direction):
			continue
		var side := Vector2i(-direction.y, direction.x)
		var open := used.has(tile * SIDE + direction * HALF)
		for i in range(-HALF, HALF + 1):
			var p := Vector2i(3, 3) + direction * HALF + side * i
			for y in range(1, 5):
				var point := Vector3i(p.x, y, p.y)
				if open and absi(i) <= 1 and y < 4:
					cells.erase(point)
					cells.erase(point - Vector3i(direction.x, 0, direction.y))
				elif room.compound or (absi(i) <= 1 and not cells.has(point)):
					cells[point] = block(point, "wood-block" if y == 4 else "stone-block")
	if opening:
		for x in range(1, 6):
			for z in range(1, 6):
				var point := Vector3i(x, 0, z)
				if x in [1, 5] or z in [1, 5]:
					cells[point] = block(point, "wood-block")
				else:
					cells.erase(point)
	asset["cells"] = cells.values()
	return asset


static func block(p: Vector3i, material: String, orientation: int = 0) -> Dictionary:
	return {"position": Prefab.components(p), "voxel": "voxels/" + material + ".json", "orientation": orientation}
