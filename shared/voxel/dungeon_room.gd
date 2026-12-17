extends RefCounted

const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const DIRECTIONS := {"west": Vector2i.LEFT, "east": Vector2i.RIGHT, "north": Vector2i.UP, "south": Vector2i.DOWN}
const JsonFile = preload("res://shared/content_json.gd")
const FACES := {"west": Vector3i.LEFT, "east": Vector3i.RIGHT, "north": Vector3i.FORWARD, "south": Vector3i.BACK, "up": Vector3i.UP, "down": Vector3i.DOWN}
const SIDE := 7
const HALF := 3


# A standalone authored room is one unit. Composite rooms use a shared
# floor tile and an explicit, connected set of unit coordinates.
static func read(asset: Dictionary, group: Dictionary = {}) -> Dictionary:
	var info := _inspect_unit(asset)
	if info.has("error"):
		return info
	var clear_rim: bool = info.clear_rim
	var clear_landing: bool = info.clear_landing
	if group.get("version") == 2:
		return _volume(asset, group, info)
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
		doors.append({"at": at, "direction": direction, "key": key, "level": 0, "entry": true})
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


# Version 2 uses one reusable authored unit geometry, arbitrary connected
# 3D cells, and sockets on exposed faces. Internal vertical connections
# are downward openings; ascending between rooms still uses paired stairs.
static func load_file(root: String, reference: String) -> Dictionary:
	if not JsonFile.valid_reference(reference, "rooms"):
		return {"error": "Invalid room reference."}
	var group: Variant = JsonFile.read(root.path_join(reference)).get("data")
	if not group is Dictionary or group.get("id") != reference.get_file().get_basename():
		return {"error": "Invalid room definition."}
	return load_definition(root, group)


static func load_definition(root: String, group: Dictionary, allow_composite: bool = true) -> Dictionary:
	if not JsonFile.valid_id(group.get("id")) or not JsonFile.valid_reference(group.get("unit"), "prefabs") or not Prefab._integer(group.get("version", 1), 1, 2):
		return {"error": "Invalid room definition."}
	var loaded := Prefab.load_file(root, group.unit)
	if loaded.has("error"):
		return loaded
	var asset: Dictionary = loaded.data
	if group.has("geometry"):
		if group.get("version") != 2:
			return {"error": "Embedded geometry requires room version 2."}
		var error := Prefab.validate(root, group.geometry)
		if not error.is_empty():
			return {"error": error}
		asset = group.geometry
	if group.get("version") == 2:
		if not _solid_floor(root, asset):
			return {"error": "Room floors must use solid cube voxels."}
		var overrides: Variant = group.get("unit_geometry", [])
		if not overrides is Array or overrides.size() > 128:
			return {"error": "Invalid room unit geometry overrides."}
		for override in overrides:
			if not override is Dictionary or not Prefab._vector(override.get("at"), -64, 64):
				return {"error": "Invalid room unit override."}
			var geometry: Variant = override.get("geometry")
			var error := Prefab.validate(root, geometry)
			if not error.is_empty():
				return {"error": error}
			if not _solid_floor(root, geometry):
				return {"error": "Room floors must use solid cube voxels."}
	var room := read(asset, group)
	if room.has("error"):
		return room
	if group.has("category"):
		if not JsonFile.valid_id(group.category):
			return {"error": "Invalid room category."}
		room["category"] = group.category
	if group.has("composite"):
		if not allow_composite or group.get("version") != 2 or group.has("procedural"):
			return {"error": "Composite parts must be non-procedural version 2 rooms; nesting is not supported."}
		return _load_composite(root, group, room)
	if group.has("procedural"):
		var rules: Variant = group.procedural
		if group.get("version") != 2 or not rules is Dictionary or not Prefab._integer(rules.get("min_cells"), 1, 32) or not Prefab._integer(rules.get("max_cells"), int(rules.min_cells), 32) or not Prefab._integer(rules.get("max_levels", 1), 1, 4) or not Prefab._integer(rules.get("min_levels", 1), 1, mini(int(rules.get("max_levels", 1)), int(rules.min_cells))):
			return {"error": "Invalid procedural room cell or level bounds."}
		if int(rules.min_cells) < maxi(1, 2 * int(rules.get("min_levels", 1)) - 2):
			return {"error": "Multi-level procedural rooms need enough cells for staggered landings."}
		if group.has("unit_geometry") or group.has("geometry"):
			return {"error": "Procedural rooms use Octotile geometry, not authored cell overrides."}
		room["procedural"] = rules.duplicate(true)
	return room



# Grow a connected volume from a top-level entry region. Downward cells
# may be reached by shafts; no claim of upward traversal is made.
static func generate(template: Dictionary, seed: String) -> Dictionary:
	if not template.has("procedural"):
		return template
	var rules: Dictionary = template.procedural
	var rng := RandomNumberGenerator.new()
	rng.seed = seed.hash()
	var count := rng.randi_range(int(rules.min_cells), int(rules.max_cells))
	var levels := rng.randi_range(int(rules.get("min_levels", 1)), mini((count + 2) / 2, int(rules.get("max_levels", 1))))
	var occupied: Array[Vector3i] = []
	var seen: Dictionary = {}
	var current := Vector3i.ZERO
	occupied.append(current)
	seen[current] = true
	for y in range(1, levels):
		if y > 1:
			current += Vector3i.RIGHT
			occupied.append(current)
			seen[current] = true
		current += Vector3i.DOWN
		occupied.append(current)
		seen[current] = true
	while occupied.size() < count:
		var candidates: Array[Vector3i] = []
		for cell in occupied:
			for direction: Vector3i in [Vector3i.RIGHT, Vector3i.LEFT, Vector3i.FORWARD, Vector3i.BACK, Vector3i.DOWN]:
				var next := cell + direction
				if next.y >= 1 - levels and not seen.has(next) and next not in candidates:
					# Avoid a middle cell with two open shaft faces; each
					# descent has a solid staggered landing.
					if (seen.has(next + Vector3i.UP) and seen.has(next + Vector3i.DOWN)) or (seen.has(next + Vector3i.UP) and seen.has(next + Vector3i.UP * 2)) or (seen.has(next + Vector3i.DOWN) and seen.has(next + Vector3i.DOWN * 2)):
						continue
					candidates.append(next)
		if candidates.is_empty():
			return {"error": "Cannot grow a room within the authored cell and level bounds."}
		var point: Vector3i = candidates[rng.randi_range(0, candidates.size() - 1)]
		occupied.append(point)
		seen[point] = true
	var openings: Array = []
	for cell in occupied:
		for face in FACES:
			var direction: Vector3i = FACES[face]
			if direction.y != 0 or seen.has(cell + direction):
				continue
			openings.append([cell.x, cell.y, cell.z, face])
	var group := {"id": template.id, "version": 2, "occupied_cells": occupied.map(Prefab.components), "openings": openings}
	var result := _volume(template.asset, group, _inspect_unit(template.asset))
	if not result.has("error"):
		result["procedural_instance"] = true
		result["category"] = template.get("category", template.id)
	return result


static func _inspect_unit(asset: Dictionary) -> Dictionary:
	if asset.is_empty() or Prefab.coordinate(asset.size) != Vector3i.ONE * SIDE or Prefab.coordinate(asset.anchor) != Vector3i(3, 1, 3):
		return {"error": "A dungeon unit must be 7 x 7 x 7 with anchor [3,1,3]."}
	var floor_cells := 0
	var clear_rim := true
	var clear_landing := true
	var clear_cross := true
	for cell in asset.cells:
		if cell.position[1] == 0 and cell.voxel != Prefab.AIR:
			floor_cells += 1
		elif cell.voxel != Prefab.AIR:
			var p := Prefab.coordinate(cell.position)
			var radius := maxi(absi(p.x - HALF), absi(p.z - HALF))
			clear_landing = clear_landing and radius > 1
			clear_rim = clear_rim and radius > 2
			if p.y <= 3 and (absi(p.x - HALF) <= 1 or absi(p.z - HALF) <= 1):
				clear_cross = false
	if floor_cells != SIDE * SIDE:
		return {"error": "A dungeon unit must have a complete floor."}
	return {"clear_rim": clear_rim, "clear_landing": clear_landing, "clear_cross": clear_cross}


static func _solid_floor(root: String, asset: Dictionary) -> bool:
	var checked: Dictionary = {}
	for cell in asset.cells:
		if int(cell.position[1]) != 0 or cell.voxel == Prefab.AIR:
			continue
		if checked.has(cell.voxel):
			continue
		var voxel: Variant = JsonFile.read(root.path_join(cell.voxel)).get("data")
		if not voxel is Dictionary or voxel.get("shape") != "shapes/cube.json" or voxel.has("trigger"):
			return false
		checked[cell.voxel] = true
	return true


static func _volume(asset: Dictionary, group: Dictionary, info: Dictionary) -> Dictionary:
	var cells: Variant = group.get("occupied_cells")
	var sockets: Variant = group.get("openings")
	if not JsonFile.valid_id(group.get("id")) or not cells is Array or cells.is_empty() or cells.size() > 128 or not sockets is Array or sockets.is_empty() or sockets.size() > cells.size() * 6:
		return {"error": "Invalid 3D room occupancy or openings."}
	var occupied: Array[Vector3i] = []
	var units: Dictionary = {}
	var footprint: Dictionary = {}
	for value in cells:
		if not Prefab._vector(value, -64, 64):
			return {"error": "Invalid room occupancy cell."}
		var cell := Prefab.coordinate(value)
		if units.has(cell):
			return {"error": "Duplicate room occupancy cell."}
		units[cell] = true
		occupied.append(cell)
		footprint[Vector2i(cell.x, cell.z)] = true
	if not units.has(Vector3i.ZERO):
		return {"error": "Room must contain its origin cell [0,0,0]."}
	if _reachable(units, Vector3i.ZERO, true).size() != units.size():
		return {"error": "Room volume must be face-connected."}
	var tiles: Dictionary = {}
	var details: Dictionary = {}
	for cell in occupied:
		details[cell] = info
	var overrides: Variant = group.get("unit_geometry", [])
	if not overrides is Array:
		return {"error": "Invalid room unit geometry overrides."}
	for override in overrides:
		if not override is Dictionary or not Prefab._vector(override.get("at"), -64, 64) or not override.get("geometry") is Dictionary:
			return {"error": "Invalid room unit override."}
		var cell := Prefab.coordinate(override.at)
		if not units.has(cell) or tiles.has(cell):
			return {"error": "Unit override must address a unique occupied cell."}
		var detail := _inspect_unit(override.geometry)
		if detail.has("error"):
			return detail
		tiles[cell] = override.geometry
		details[cell] = detail
	for cell in occupied:
		if not details[cell].clear_cross:
			return {"error": "Room unit obstructs the central three-wide passage."}
		if units.has(cell + Vector3i.DOWN) and not (details[cell].clear_rim and details[cell + Vector3i.DOWN].clear_landing):
			return {"error": "Internal vertical opening has an obstructed rim or landing."}
	var doors: Array[Dictionary] = []
	var vertical: Dictionary = {}
	var claimed: Dictionary = {}
	for socket in sockets:
		if not socket is Array or socket.size() != 4 or not Prefab._vector(socket.slice(0, 3), -64, 64) or not FACES.has(socket[3]):
			return {"error": "Invalid room face opening."}
		var at := Prefab.coordinate(socket.slice(0, 3))
		var direction: Vector3i = FACES[socket[3]]
		var key := at * SIDE + direction * HALF
		if not units.has(at) or units.has(at + direction) or claimed.has(key):
			return {"error": "Each opening must occupy a unique exposed unit face."}
		claimed[key] = true
		if direction.y != 0:
			if (direction.y < 0 and not details[at].clear_rim) or (direction.y > 0 and not details[at].clear_landing):
				return {"error": "Vertical opening has an obstructed landing or rim."}
			vertical[key] = true
		else:
			var reachable := _reachable(units, at, false)
			doors.append({"at": Vector2i(at.x, at.z), "level": at.y, "direction": Vector2i(direction.x, direction.z), "key": key, "entry": reachable.size() == units.size()})
	if not doors.any(func(door: Dictionary) -> bool: return door.entry):
		return {"error": "No horizontal entry reaches every room cell through directed openings."}
	return {"id": group.id, "asset": asset, "doors": doors, "footprint": footprint, "occupied": occupied,
		"volume": units, "vertical": vertical, "sockets": sockets.duplicate(true), "tiles": tiles, "details": details, "compound": true, "clear_rim": true, "clear_landing": true}


static func _reachable(units: Dictionary, start: Vector3i, undirected: bool) -> Dictionary:
	var seen := {start: true}
	var queue: Array[Vector3i] = [start]
	while not queue.is_empty():
		var at: Vector3i = queue.pop_back()
		for direction: Vector3i in FACES.values():
			if direction == Vector3i.UP and not undirected:
				continue
			var other := at + direction
			if units.has(other) and not seen.has(other):
				seen[other] = true
				queue.append(other)
	return seen


static func permits_drop(room: Dictionary, cell: Vector3i, direction: Vector3i) -> bool:
	return not room.has("volume") or room.vertical.has(cell * SIDE + direction * HALF)


static func fit_cell(room: Dictionary, cell: Vector3i, used: Dictionary, opening: bool = false, receiving: bool = false, profile: Dictionary = {}, seed: String = "") -> Dictionary:
	if not room.has("volume"):
		return fit(room, Vector2i(cell.x, cell.z), used, opening)
	var faces: Dictionary = {}
	for direction: Vector3i in FACES.values():
		if direction.y == 0:
			faces[direction] = "open" if room.volume.has(cell + direction) else ("door" if used.has(cell * SIDE + direction * HALF) else "closed")
	faces[Vector3i.DOWN] = "open" if opening or room.volume.has(cell + Vector3i.DOWN) else "closed"
	faces[Vector3i.UP] = "open" if receiving or room.volume.has(cell + Vector3i.UP) else "closed"
	var source: Dictionary = {} if room.get("procedural_instance", false) else room.tiles.get(cell, room.asset)
	return Octotile.compose(Octotile.default_profile("room") if profile.is_empty() else profile, faces, seed, true, false, source)


# Slots use room-grid offsets relative to the mandatory core. Each candidate
# references a validated room part, with independently permitted quarter turns.
# Enumerate a bounded Cartesian product once at content load, deduplicate
# identical selections, and let the layout try all valid resolved geometries.
const MAX_COMPOSITE_CHOICES := 256


static func _load_composite(root: String, group: Dictionary, core: Dictionary) -> Dictionary:
	var recipe: Variant = group.composite
	if not recipe is Dictionary or not recipe.get("slots") is Array or recipe.slots.size() > 16:
		return {"error": "Composite requires an array of at most 16 slots."}
	var combinations: Array = [[]]
	var ids: Dictionary = {}
	var loaded: Dictionary = {}
	for slot in recipe.slots:
		if not slot is Dictionary or not JsonFile.valid_id(slot.get("id")) or ids.has(slot.id) or not Prefab._vector(slot.get("at"), -64, 64) or not slot.get("candidates") is Array or slot.candidates.is_empty() or not slot.get("optional", false) is bool:
			return {"error": "Invalid composite slot, position, or candidate pool."}
		ids[slot.id] = true
		var mutex: Variant = slot.get("exclusive_group", "")
		if not mutex is String or (not mutex.is_empty() and not JsonFile.valid_id(mutex)):
			return {"error": "Invalid composite exclusive group."}
		var choices: Array = [null] if slot.get("optional", false) else []
		for candidate in slot.candidates:
			if not candidate is Dictionary or not JsonFile.valid_reference(candidate.get("room"), "rooms"):
				return {"error": "Invalid composite part reference."}
			var path: String = candidate.room
			if not loaded.has(path):
				var data: Variant = JsonFile.read(root.path_join(path)).get("data")
				if not data is Dictionary or data.get("id") != path.get_file().get_basename():
					return {"error": "Missing composite part: " + path}
				var part := load_definition(root, data, false)
				if part.has("error"):
					return part
				if not part.has("volume") or part.has("procedural"):
					return {"error": "Composite parts must have fixed version 2 occupancy."}
				loaded[path] = part
			var rotations: Variant = candidate.get("rotations", [0])
			if not rotations is Array or rotations.is_empty() or rotations.size() > 4:
				return {"error": "Invalid composite part rotations."}
			var seen: Dictionary = {}
			for turn in rotations:
				if not Prefab._integer(turn, 0, 3) or seen.has(int(turn)):
					return {"error": "Invalid or duplicate composite part rotation."}
				seen[int(turn)] = true
				choices.append({"id": slot.id, "at": Prefab.coordinate(slot.at), "turns": int(turn), "part": loaded[path], "exclusive": mutex})
		if combinations.size() * choices.size() > MAX_COMPOSITE_CHOICES:
			return {"error": "Composite exceeds the bounded 256-combination search; narrow its candidate pools."}
		var expanded: Array = []
		for prefix in combinations:
			for choice in choices:
				expanded.append(prefix + [choice])
		combinations = expanded
	var variants: Array[Dictionary] = []
	var rejected: Array[String] = []
	for choices in combinations:
		var variant := _assemble_composite(group.id, core, choices)
		if variant.has("error"):
			if variant.error not in rejected:
				rejected.append(variant.error)
		else:
			variants.append(variant)
	if variants.is_empty():
		return {"error": "No compatible composite variant: " + "; ".join(rejected)}
	core["composite_variants"] = variants
	core["composite_diagnostics"] = rejected
	return core


static func _assemble_composite(id: String, core: Dictionary, choices: Array) -> Dictionary:
	var parts: Array = [{"id": "core", "part": core, "at": Vector3i.ZERO, "turns": 0, "exclusive": ""}]
	var selection: Dictionary = {}
	var exclusive: Dictionary = {}
	for choice in choices:
		if choice == null:
			continue
		if not choice.exclusive.is_empty():
			if exclusive.has(choice.exclusive):
				return {"error": "Mutually exclusive slots selected: " + choice.exclusive}
			exclusive[choice.exclusive] = true
		parts.append(choice)
		selection[choice.id] = {"part": choice.part.id, "turns": choice.turns}
	var owners: Dictionary = {}
	var sockets: Dictionary = {}
	var overrides: Array = []
	for part in parts:
		var room: Dictionary = part.part
		var turns: int = part.turns
		for cell: Vector3i in room.occupied:
			var at: Vector3i = part.at + Prefab.rotate(cell, turns)
			if owners.has(at):
				return {"error": "Overlapping composite parts at " + str(at)}
			owners[at] = part.id
			var geometry: Dictionary = room.tiles.get(cell, room.asset)
			# Resolved rooms never mutate their source geometry. Share the
			# common zero-turn tiles instead of duplicating every voxel.
			if turns != 0:
				geometry = geometry.duplicate(true)
				geometry.cells = Prefab.placement(geometry, Vector3i(3, 1, 3), turns)
				for marker in geometry.get("markers", {}):
					geometry.markers[marker] = Prefab.components(Prefab.rotate(Prefab.coordinate(geometry.markers[marker]) - Vector3i(3, 1, 3), turns) + Vector3i(3, 1, 3))
			overrides.append({"at": Prefab.components(at), "geometry": geometry})
		for socket in room.sockets:
			var at: Vector3i = part.at + Prefab.rotate(Prefab.coordinate(socket.slice(0, 3)), turns)
			var direction := Prefab.rotate(FACES[socket[3]], turns)
			sockets[at * SIDE + direction * HALF] = [at.x, at.y, at.z, FACES.find_key(direction)]
	# An adjacency across parts is legal only when both sides declared the
	# interface. Internal faces of a single part retain the existing contract.
	for at: Vector3i in owners:
		for direction: Vector3i in FACES.values():
			var next := at + direction
			if not owners.has(next) or owners[next] == owners[at]:
				continue
			if not sockets.has(at * SIDE + direction * HALF) or not sockets.has(next * SIDE - direction * HALF):
				return {"error": "Unmatched composite interface at " + str(at) + " / " + str(direction)}
	var openings: Array = []
	for socket in sockets.values():
		var at := Prefab.coordinate(socket.slice(0, 3))
		if not owners.has(at + FACES[socket[3]]):
			openings.append(socket)
	var merged := {"id": id, "version": 2, "occupied_cells": owners.keys().map(Prefab.components), "openings": openings, "unit_geometry": overrides}
	var resolved := _volume(core.asset, merged, _inspect_unit(core.asset))
	if not resolved.has("error"):
		resolved["composite_selection"] = selection
		resolved["category"] = core.get("category", id)
	return resolved
