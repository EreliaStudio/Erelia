extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const SURFACES := {"floor": Vector3i.DOWN, "ceiling": Vector3i.UP, "west": Vector3i.LEFT, "east": Vector3i.RIGHT, "north": Vector3i.FORWARD, "south": Vector3i.BACK}


# Profiles are selected in order: mandatory slot, room ID, default.
# The same validated catalog is consumed by Studio and authoritative assembly.
static func load_profiles(root: String, data: Variant) -> Dictionary:
	if not data is Dictionary or data.size() > 128:
		return {"error": "Invalid decoration profiles."}
	var profiles: Dictionary = {}
	var supports: Dictionary = {}
	if not data.is_empty():
		for filename in DirAccess.get_files_at(root.path_join("voxels")):
			if not filename.ends_with(".json"):
				continue
			var reference := "voxels/" + filename
			var voxel: Variant = JsonFile.read(root.path_join(reference)).get("data")
			if voxel is Dictionary and voxel.get("shape") == "shapes/cube.json" and not voxel.has("trigger"):
				supports[reference] = true
	for id in data:
		var profile: Variant = data[id]
		if not JsonFile.valid_id(id) or not profile is Dictionary or not Prefab._integer(profile.get("count", 1), 0, 32) or not Prefab._integer(profile.get("spacing", 0), 0, 6) or not Prefab._integer(profile.get("clearance", 0), 0, 2):
			return {"error": "Invalid decoration profile: " + str(id)}
		var probability: Variant = profile.get("probability", 1.0)
		if not (probability is float or probability is int) or not is_finite(float(probability)) or probability < 0 or probability > 1:
			return {"error": "Invalid decoration probability."}
		var pool: Variant = profile.get("prefabs", [])
		var surfaces: Variant = profile.get("surfaces", ["floor"])
		var rotations: Variant = profile.get("rotations", [0, 1, 2, 3])
		var points: Variant = profile.get("points", [])
		var exclusions: Variant = profile.get("excluded", [])
		if not pool is Array or pool.size() > 64 or not surfaces is Array or surfaces.is_empty() or not rotations is Array or rotations.is_empty() or not points is Array or not exclusions is Array:
			return {"error": "Invalid decoration pool, surfaces, rotations or points."}
		for surface in surfaces:
			if not SURFACES.has(surface):
				return {"error": "Invalid decoration support type."}
		for rotation in rotations:
			if not Prefab._integer(rotation, 0, 3):
				return {"error": "Invalid decoration rotation."}
		for point in points + exclusions:
			if not Prefab._vector(point, 0, 6):
				return {"error": "Decoration points and exclusions use unit-local voxel coordinates."}
		var regions := _regions(profile.get("regions", []))
		var protected_regions := _regions(profile.get("protected_regions", []))
		if regions.has("error") or protected_regions.has("error"):
			return {"error": "Invalid decoration region bounds."}
		for point in regions:
			var row := Prefab.components(point)
			if row not in points:
				points = points + [row]
		for point in protected_regions:
			var row := Prefab.components(point)
			if row not in exclusions:
				exclusions = exclusions + [row]
		var assets: Array[Dictionary] = []
		for reference in pool:
			if not JsonFile.valid_reference(reference, "prefabs"):
				return {"error": "Invalid decoration prefab reference."}
			var loaded := Prefab.load_file(root, reference)
			if loaded.has("error"):
				return loaded
			if loaded.data.cells.is_empty() or Prefab.coordinate(loaded.data.size).length() > 12.2:
				return {"error": "Decoration must fit inside a room unit."}
			for cell in loaded.data.cells:
				if cell.voxel == Prefab.AIR:
					return {"error": "Decoration cannot clear structural voxels."}
				var voxel: Variant = JsonFile.read(root.path_join(cell.voxel)).get("data")
				if not voxel is Dictionary or voxel.has("trigger"):
					return {"error": "Decoration cannot contain triggers."}
			assets.append(loaded.data)
		profiles[id] = {"assets": assets, "count": int(profile.get("count", 1)), "probability": float(probability),
			"spacing": int(profile.get("spacing", 0)), "clearance": int(profile.get("clearance", 0)), "surfaces": surfaces.duplicate(),
			"rotations": rotations.duplicate(), "points": points.duplicate(true), "excluded": exclusions.duplicate(true),
			"automatic": profile.get("automatic", true), "supports": supports}
		if not profiles[id].automatic is bool:
			return {"error": "Decoration automatic must be a boolean."}
	return profiles


static func _regions(value: Variant) -> Dictionary:
	if not value is Array or value.size() > 32:
		return {"error": "Invalid regions."}
	var points: Dictionary = {}
	for region in value:
		if not region is Dictionary or not Prefab._vector(region.get("min"), 0, 6) or not Prefab._vector(region.get("max"), 0, 6):
			return {"error": "Invalid region."}
		var low := Prefab.coordinate(region.min)
		var high := Prefab.coordinate(region.max)
		if low.x > high.x or low.y > high.y or low.z > high.z:
			return {"error": "Inverted region."}
		for x in range(low.x, high.x + 1):
			for y in range(low.y, high.y + 1):
				for z in range(low.z, high.z + 1):
					points[Vector3i(x, y, z)] = true
	return points


static func apply(unit: Dictionary, profile: Dictionary, seed: String, protected: bool, authored: Dictionary = {}) -> Dictionary:
	var result := {"prefab": unit, "placed": [], "rejected": 0}
	if profile.is_empty() or protected or profile.assets.is_empty() or profile.count == 0:
		return result
	var structure: Dictionary = {}
	for cell in unit.cells:
		if cell.voxel != Prefab.AIR:
			structure[Prefab.coordinate(cell.position)] = cell
	var points: Array[Vector3i] = []
	for row in profile.points:
		points.append(Prefab.coordinate(row))
	var excluded: Dictionary = {}
	for row in profile.excluded:
		excluded[Prefab.coordinate(row)] = true
	for marker in authored.get("markers", {}):
		var point := Prefab.coordinate(authored.markers[marker])
		if marker.begins_with("decor-") and point not in points:
			points.append(point)
		elif marker.begins_with("protect-"):
			excluded[point] = true
	if profile.automatic:
		for x in [1, 5]:
			for z in [1, 5]:
				for y in range(1, 6):
					var point := Vector3i(x, y, z)
					if point not in points:
						points.append(point)
	var rng := RandomNumberGenerator.new()
	rng.seed = (seed + ":decoration").hash()
	var placed_cells: Dictionary = {}
	var cells: Array = unit.cells.duplicate()
	while not points.is_empty() and result.placed.size() < profile.count:
		var index := rng.randi_range(0, points.size() - 1)
		var point: Vector3i = points.pop_at(index)
		if rng.randf() >= profile.probability:
			continue
		var asset: Dictionary = profile.assets[rng.randi_range(0, profile.assets.size() - 1)]
		var turns: int = profile.rotations[rng.randi_range(0, profile.rotations.size() - 1)]
		var candidate := Prefab.placement(asset, point, turns)
		if not _valid(candidate, profile, structure, placed_cells, excluded):
			result.rejected += 1
			continue
		for cell in candidate:
			placed_cells[Prefab.coordinate(cell.position)] = true
		cells.append_array(candidate)
		result.placed.append({"prefab": asset.id, "at": point, "turns": turns})
	var decorated := unit.duplicate(false)
	decorated.cells = cells
	result.prefab = decorated
	return result


static func _valid(candidate: Array[Dictionary], profile: Dictionary, structure: Dictionary, placed: Dictionary, excluded: Dictionary) -> bool:
	var footprint: Dictionary = {}
	for cell in candidate:
		var point := Prefab.coordinate(cell.position)
		# Protect the full three-wide navigation cross, every face, and
		# the ceiling/floor. Placement never replaces or removes geometry.
		if not Prefab.in_bounds(point, Vector3i.ONE * 7) or point.y not in range(1, 6) or point.x not in [1, 5] or point.z not in [1, 5] or structure.has(point) or placed.has(point) or excluded.has(point):
			return false
		for other: Vector3i in placed:
			if (point - other).abs().length() <= profile.spacing:
				return false
		footprint[point] = true
	# All exposed contact-face voxels must have structural support in at
	# least one permitted direction; other decorations are not supports.
	var supported := false
	var support_direction := Vector3i.ZERO
	for surface in profile.surfaces:
		var direction: Vector3i = SURFACES[surface]
		var valid := true
		for point: Vector3i in footprint:
			if not footprint.has(point + direction) and (not structure.has(point + direction) or not profile.supports.has(structure[point + direction].voxel)):
				valid = false
				break
		if valid:
			supported = true
			support_direction = direction
			break
	if not supported:
		return false
	if profile.clearance > 0:
		for point: Vector3i in footprint:
			for dx in range(-profile.clearance, profile.clearance + 1):
				for dy in range(-profile.clearance, profile.clearance + 1):
					for dz in range(-profile.clearance, profile.clearance + 1):
						var offset := Vector3i(dx, dy, dz)
						if offset == Vector3i.ZERO or offset.length() > profile.clearance or offset == support_direction * int(offset.length()):
							continue
						if structure.has(point + offset):
							return false
			for other: Vector3i in placed:
				if (point - other).abs().length() <= profile.clearance:
					return false
			for other: Vector3i in excluded:
				if (point - other).abs().length() <= profile.clearance:
					return false
	return true
