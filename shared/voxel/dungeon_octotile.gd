extends RefCounted

# A seven-voxel tile has two three-voxel halves and a common center
# plane on each axis. Fragments own disjoint coordinates; seams are
# derived from the same face contract rather than stamped twice.
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Voxel = preload("res://shared/voxel/definition.gd")
const SIDES := [Vector3i.RIGHT, Vector3i.FORWARD, Vector3i.LEFT, Vector3i.BACK]
const MODES := ["closed", "door", "open"]
const DEFAULTS := {
	"corridor": ["octotiles/corridor-stone.json", "octotiles/corridor-timber.json"],
	"room": ["octotiles/room-stone.json", "octotiles/room-timber.json"],
}


static func default_profile(kind: String) -> Dictionary:
	return {"id": kind + "-default", "type": kind, "materials": {
		"floor": "voxels/wood-block.json", "wall": "voxels/stone-block.json",
		"ceiling": "voxels/stone-block.json", "rim": "voxels/wood-block.json"},
		"quadrants": {}, "octants": {}}


static func load_pools(root: String, data: Dictionary) -> Dictionary:
	var authored: Variant = data.get("octotiles", {})
	if not authored is Dictionary:
		return {"error": "Octotiles must contain corridor and room lists."}
	for key in authored:
		if key not in ["corridors", "rooms"]:
			return {"error": "Unknown Octotile type: " + str(key)}
	var pools: Dictionary = {}
	for kind in ["corridor", "room"]:
		var key: String = kind + "s"
		var refs: Variant = authored.get(key, DEFAULTS[kind])
		if not refs is Array or refs.is_empty() or refs.size() > 32:
			return {"error": "Octotile lists must contain 1–32 definitions."}
		var pool: Array[Dictionary] = []
		var seen: Dictionary = {}
		for reference in refs:
			if not JsonFile.valid_reference(reference, "octotiles") or seen.has(reference):
				return {"error": "Invalid or duplicate Octotile reference."}
			seen[reference] = true
			if not authored.has(key) and not FileAccess.file_exists(root.path_join(reference)):
				continue # Old external workspaces keep their original materials.
			var profile := load_file(root, reference, kind)
			if profile.has("error"):
				return profile
			pool.append(profile)
		if pool.is_empty():
			pool.append(default_profile(kind))
		pools[kind] = pool
	return pools


static func load_file(root: String, reference: String, kind: String) -> Dictionary:
	if not JsonFile.valid_reference(reference, "octotiles") or kind not in ["corridor", "room"]:
		return {"error": "Invalid Octotile reference or type."}
	var loaded := JsonFile.read(root.path_join(reference))
	var data: Variant = loaded.get("data")
	if not data is Dictionary or data.get("version") != 1 or data.get("id") != reference.get_file().get_basename() or data.get("type") != kind:
		return {"error": "Invalid Octotile definition or mismatched type: " + reference}
	return validate_definition(root, data)


static func validate_definition(root: String, data: Dictionary) -> Dictionary:
	var kind: Variant = data.get("type")
	if not JsonFile.valid_id(data.get("id")) or data.get("version") != 1 or kind not in ["corridor", "room"]:
		return {"error": "Invalid Octotile definition."}
	var materials: Variant = data.get("materials")
	if not materials is Dictionary or materials.size() != 4:
		return {"error": "Octotile requires floor, wall, ceiling and rim materials."}
	var checked: Dictionary = {}
	for name in ["floor", "wall", "ceiling", "rim"]:
		if not _solid(root, materials.get(name), checked):
			return {"error": "Octotile material must be a solid opaque cube: " + name}
	var result := default_profile(kind)
	result.id = data.id
	result.materials = materials.duplicate()
	for group in ["quadrants", "octants"]:
		var fragments: Variant = data.get(group, {})
		if not fragments is Dictionary or (kind == "room" and group == "quadrants" and not fragments.is_empty()):
			return {"error": "Invalid Octotile fragment group: " + group}
		for key in fragments:
			var state := _state(key, group)
			if state.is_empty() or not fragments[key] is Array or fragments[key].is_empty() or fragments[key].size() > 32:
				return {"error": "Invalid Octotile mask or variant list: " + str(key)}
			var variants: Array[Dictionary] = []
			for path in fragments[key]:
				var prefab := Prefab.load_file(root, str(path))
				if prefab.has("error"):
					return prefab
				var error := _validate_fragment(root, prefab.data, result, state, group, checked)
				if not error.is_empty():
					return {"error": str(path) + ": " + error}
				variants.append(prefab.data)
			result[group][key] = variants
	return result


static func _solid(root: String, reference: Variant, checked: Dictionary) -> bool:
	if not JsonFile.valid_reference(reference, "voxels"):
		return false
	if not checked.has(reference):
		var data: Variant = JsonFile.read(root.path_join(reference)).get("data")
		var valid: bool = data is Dictionary and data.get("id") == reference.get_file().get_basename() and data.get("shape") == "shapes/cube.json" and not data.has("trigger") and not Voxel.resolve_geometry(root, data).has("error")
		if valid:
			for binding in data.slots.values():
				valid = valid and binding.opacity == 1
		checked[reference] = valid
	return checked[reference]


# Mask order is canonical east, north, then the vertical face. Rotation
# around Y maps it to the other three corners without flipping gravity.
static func _state(key: String, group: String) -> Dictionary:
	var bits := key.split("-")
	if group == "quadrants":
		if bits.size() != 2 or bits[0] not in MODES or bits[1] not in MODES:
			return {}
		return {"half": "all", "east": bits[0], "north": bits[1], "vertical": "closed", "shaft": false}
	if key in ["shaft-bottom", "shaft-top"]:
		return {"half": bits[1], "east": "closed", "north": "closed", "vertical": "open", "shaft": true}
	if bits.size() != 4 or bits[0] not in ["bottom", "top"] or bits[1] not in MODES or bits[2] not in MODES or bits[3] not in ["open", "closed"]:
		return {}
	return {"half": bits[0], "east": bits[1], "north": bits[2], "vertical": bits[3], "shaft": false}


static func _size(group: String) -> Vector3i:
	return Vector3i(3, 7 if group == "quadrants" else 3, 3)


static func _canonical(point: Vector3i, state: Dictionary) -> Vector3i:
	return point + Vector3i(4, 4 if state.half == "top" else 0, 0)


static func _canonical_faces(state: Dictionary) -> Dictionary:
	var faces := {Vector3i.RIGHT: state.east, Vector3i.FORWARD: state.north}
	faces[Vector3i.UP if state.half == "top" else Vector3i.DOWN] = state.vertical
	return faces


# Required shell voxels are invariant. Authored variants may additionally
# occupy safe interior corners away from all seams, doorways and shafts.
static func _validate_fragment(root: String, prefab: Dictionary, profile: Dictionary, state: Dictionary, group: String, checked: Dictionary) -> String:
	var size := _size(group)
	if Prefab.coordinate(prefab.size) != size or Prefab.coordinate(prefab.anchor) != Vector3i.ZERO:
		return "Fragment must use size %s and anchor [0,0,0]." % str(size)
	var expected: Dictionary = {}
	var faces := _canonical_faces(state)
	for x in range(size.x):
		for y in range(size.y):
			for z in range(size.z):
				var point := Vector3i(x, y, z)
				if not _material(_canonical(point, state), faces, profile, state.shaft).is_empty():
					expected[point] = true
	for cell in prefab.cells:
		var point := Prefab.coordinate(cell.position)
		if cell.voxel == Prefab.AIR:
			if expected.has(point):
				return "Fragment clears required shell voxel."
			continue
		var required := expected.erase(point)
		if (not required and not _detail_allowed(_canonical(point, state), state)) or not _solid(root, cell.voxel, checked):
			return "Fragment blocks a passage or uses a non-solid shell voxel."
	return "" if expected.is_empty() else "Fragment is missing required shell voxels."


static func _detail_allowed(point: Vector3i, state: Dictionary) -> bool:
	# A one-voxel-high solid corner accent can never obstruct the central
	# three-wide walkways, cross a fragment seam or block a shaft landing.
	return not state.shaft and state.vertical == "closed" and point.y == 1 and point.x in [1, 5] and point.z in [1, 5]


static func choose(pools: Dictionary, kind: String, seed: String) -> Dictionary:
	var choices: Array = pools.get(kind, [])
	return default_profile(kind) if choices.is_empty() else choices[_index(seed, choices.size())]


static func _index(seed: String, count: int) -> int:
	return seed.sha256_text().substr(0, 8).hex_to_int() % count


static func _material(p: Vector3i, faces: Dictionary, profile: Dictionary, shaft: bool) -> String:
	var radius := maxi(absi(p.x - 3), absi(p.z - 3))
	if shaft:
		return profile.materials.wall if radius == 2 else ""
	if p.y == 0:
		if faces.get(Vector3i.DOWN, "closed") == "open":
			if radius <= 1:
				return ""
			if radius == 2:
				return profile.materials.rim
		return profile.materials.floor
	if p.y == 6:
		return "" if faces.get(Vector3i.UP, "closed") == "open" and radius <= 1 else profile.materials.ceiling
	for side: Vector3i in SIDES:
		var relative := p - Vector3i(3, p.y, 3)
		if relative.x * side.x + relative.z * side.z != 3:
			continue
		var mode: String = faces.get(side, "closed")
		if mode == "open":
			continue
		var across := absi(relative.z if side.x != 0 else relative.x)
		if mode == "door" and across <= 1 and p.y <= 3:
			continue
		return profile.materials.wall
	return ""


static func _block(point: Vector3i, reference: String, orientation: int = 0) -> Dictionary:
	return {"position": Prefab.components(point), "voxel": reference, "orientation": orientation}


static func compose(profile: Dictionary, faces: Dictionary, seed: String, volume: bool, shaft: bool = false, source: Dictionary = {}) -> Dictionary:
	var cells: Dictionary = {}
	var group := "octants" if volume else "quadrants"
	var size := _size(group)
	var halves := ["bottom", "top"] if volume else ["all"]
	for turns in range(4):
		var east := Prefab.rotate(Vector3i.RIGHT, turns)
		var north := Prefab.rotate(Vector3i.FORWARD, turns)
		for half: String in halves:
			var vertical := Vector3i.UP if half == "top" else Vector3i.DOWN
			var key := "%s-%s" % [faces.get(east, "closed"), faces.get(north, "closed")]
			if volume:
				key = "shaft-" + half if shaft else "%s-%s-%s" % [half, key, faces.get(vertical, "closed")]
			var state := _state(key, group)
			var variants: Array = profile[group].get(key, [])
			if not variants.is_empty():
				var prefab: Dictionary = variants[_index(seed + ":" + str(turns) + ":" + half, variants.size())]
				for cell in prefab.cells:
					if cell.voxel == Prefab.AIR:
						continue
					var p := _rotate(_canonical(Prefab.coordinate(cell.position), state), turns)
					cells[p] = _block(p, cell.voxel, posmod(int(cell.orientation) + turns, 4) + (4 if int(cell.orientation) >= 4 else 0))
			else:
				for x in range(size.x):
					for y in range(size.y):
						for z in range(size.z):
							var p := _rotate(_canonical(Vector3i(x, y, z), state), turns)
							var material := _material(p, faces, profile, shaft)
							if not material.is_empty():
								cells[p] = _block(p, material)
	# Center axes/planes are single-owner seams, not duplicate fragments.
	for x in range(7):
		for y in range(7):
			for z in range(7):
				if x != 3 and z != 3 and (not volume or y != 3):
					continue
				var p := Vector3i(x, y, z)
				var material := _material(p, faces, profile, shaft)
				if not material.is_empty():
					cells[p] = _block(p, material)
	# Authoring preserves room floors and internal decorations, while the
	# Octotile owns every wall, ceiling and actual carved shaft opening.
	for voxel in source.get("cells", []):
		var p := Prefab.coordinate(voxel.position)
		var radius := maxi(absi(p.x - 3), absi(p.z - 3))
		if voxel.voxel == Prefab.AIR:
			continue
		if p.y == 0 and cells.has(p) and not (faces.get(Vector3i.DOWN, "closed") == "open" and radius <= 2):
			cells[p] = voxel
		elif p.y > 0 and p.y < 6 and radius < 3 and not cells.has(p):
			# Preserve authored interior details except in the two-row
			# approach to a matched door or shared room face.
			var blocks_access := false
			if p.y <= 3:
				for side: Vector3i in SIDES:
					var relative := p - Vector3i(3, p.y, 3)
					if faces.get(side, "closed") != "closed" and relative.x * side.x + relative.z * side.z >= 2 and absi(-relative.x * side.z + relative.z * side.x) <= 1:
						blocks_access = true
						break
			if not blocks_access:
				cells[p] = voxel
	return {"id": profile.id, "anchor": [3, 1, 3], "size": [7, 7, 7], "cells": cells.values()}


static func _rotate(point: Vector3i, turns: int) -> Vector3i:
	return Prefab.rotate(point - Vector3i(3, 0, 3), turns) + Vector3i(3, 0, 3)


static func passage(ports: Array[Vector3i], profile: Dictionary, seed: String) -> Dictionary:
	var faces: Dictionary = {}
	for port in ports:
		faces[port] = "open" if port.y != 0 else "door"
	var vertical := Vector3i.UP in ports or Vector3i.DOWN in ports
	var through := ports.size() == 2 and Vector3i.UP in ports and Vector3i.DOWN in ports
	return compose(profile, faces, seed, vertical, through)
