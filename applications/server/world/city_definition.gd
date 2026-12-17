extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const Walls = preload("res://applications/server/world/city_walls.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const HALL := "guild-hall"
const Voxel = preload("res://shared/voxel/definition.gd")
const DEFAULT_ROADS := [
	{"width": 3, "material": "voxels/dirt-block.json"},
	{"width": 3, "material": "voxels/world-road-packed.json"},
	{"width": 5, "material": "voxels/stone-block.json"},
	{"width": 5, "material": "voxels/world-road-paved.json"},
]


const DEFAULT_REFERENCE := "cities/default.json"


static func for_world(root: String, config: Dictionary) -> Dictionary:
	return load_file(root, config.get("city_prefabs", {}), config.get("city_definition", DEFAULT_REFERENCE))


static func load_file(root: String, overrides: Dictionary = {}, catalog_reference: String = DEFAULT_REFERENCE) -> Dictionary:
	if not JsonFile.valid_reference(catalog_reference, "cities"):
		return {"error": "Invalid city definition reference."}
	var loaded := JsonFile.read(root.path_join(catalog_reference))
	if loaded.has("error"):
		return loaded
	return validate(root, loaded["data"], overrides)


static func validate(root: String, candidate: Variant, overrides: Dictionary = {}) -> Dictionary:
	if not candidate is Dictionary or candidate.get("version") != 1 or not candidate.get("buildings") is Dictionary:
		return {"error": "Invalid town definition."}
	var data: Dictionary = candidate.duplicate(true)
	var buildings: Dictionary = data["buildings"]
	var error := WorldConfig.validate_city_prefabs(overrides)
	if not error.is_empty():
		return {"error": error}
	for id in overrides.get("buildings", {}):
		if not buildings.has(id) or not buildings[id] is Array or overrides["buildings"][id].size() != buildings[id].size():
			return {"error": "Building overrides must match catalog levels: " + id}
		for i in range(buildings[id].size()):
			if not buildings[id][i] is Dictionary:
				return {"error": "Invalid building level."}
			buildings[id][i]["prefabs"] = overrides["buildings"][id][i]
			buildings[id][i]["prefab"] = overrides["buildings"][id][i][0]
	if not buildings.has(HALL):
		return {"error": "Missing Guild Hall."}
	var roads := validate_roads(root, data)
	if roads.has("error"):
		return roads
	data["roads"] = roads["data"]
	var cart := Prefab.load_file(root, str(data.get("cart", "")))
	if cart.has("error") or not Layout.fits_prefab(Layout.HALL_SIZE, cart.get("data", {})):
		return {"error": "Invalid installation cart."}
	var assets: Dictionary = {"cart": cart["data"]}
	var interactions: Variant = data.get("interactions", {})
	if not interactions is Dictionary:
		return {"error": "Invalid city interaction bindings."}
	for id in interactions:
		if (id != "cart" and not buildings.has(id)) or not interactions[id] is Dictionary:
			return {"error": "Invalid interaction owner."}
		for marker in interactions[id]:
			if not JsonFile.valid_id(marker) or not JsonFile.valid_id(interactions[id][marker]):
				return {"error": "Invalid marker or service ID."}
	for marker in interactions.get("cart", {}):
		if not cart["data"].get("markers", {}).has(marker):
			return {"error": "Missing cart interaction marker."}
	for id in buildings:
		var levels: Variant = buildings[id]
		if not JsonFile.valid_id(id) or not levels is Array or levels.is_empty() or levels.size() > 16:
			return {"error": "Invalid building levels."}
		if id != HALL and buildings[HALL] is Array and levels.size() > buildings[HALL].size():
			return {"error": "Building level exceeds maximum Guild Hall level: " + id}
		var parcel := Layout.HALL_SIZE if id == HALL else Layout.BUILDING_SIZE
		for level in levels:
			if not level is Dictionary or not level.get("requires") is Dictionary or not level.get("cost") is Dictionary:
				return {"error": "Invalid level definition."}
			for resource in level["cost"]:
				if not JsonFile.valid_id(resource) or not _integer(level["cost"][resource], 1, 1000000):
					return {"error": "Invalid construction cost."}
			var choices: Variant = level.get("prefabs", [level.get("prefab", "")])
			if not choices is Array or choices.is_empty():
				return {"error": "Empty building prefab list."}
			for reference in choices:
				var prefab := Prefab.load_file(root, str(reference))
				if prefab.has("error") or not Layout.fits_prefab(parcel, prefab.get("data", {})):
					return {"error": "Prefab exceeds parcel: " + str(reference)}
				for marker in interactions.get(id, {}):
					if not prefab["data"].get("markers", {}).has(marker):
						return {"error": "Missing building interaction marker: " + str(reference)}
				assets[reference] = prefab["data"]
	var walls: Variant = data.get("walls", [])
	if not walls is Array or walls.size() != buildings[HALL].size():
		return {"error": "Wall levels must match Guild Hall levels."}
	var wall_overrides: Array = overrides.get("walls", [])
	if wall_overrides.size() > walls.size():
		return {"error": "Too many wall levels."}
	for i in range(walls.size()):
		if not walls[i] is Dictionary:
			return {"error": "Invalid wall level."}
		if i < wall_overrides.size():
			walls[i].merge(wall_overrides[i], true)
		for kind in Walls.SIZES:
			var choices: Variant = walls[i].get(kind)
			if not choices is Array or choices.is_empty():
				return {"error": "Missing wall prefab choices: " + kind}
			for reference in choices:
				var prefab := Prefab.load_file(root, str(reference))
				if prefab.has("error") or not Walls.valid_module(kind, prefab.get("data", {})):
					return {"error": "Invalid wall module: " + str(reference)}
				assets[reference] = prefab["data"]
	for id in buildings:
		var levels: Array = buildings[id]
		for index in range(levels.size()):
			for prerequisite in levels[index]["requires"]:
				var target: Variant = buildings.get(prerequisite)
				var minimum: Variant = levels[index]["requires"][prerequisite]
				if prerequisite == id or not target is Array or not _integer(minimum, 1, target.size()):
					return {"error": "Invalid building prerequisite."}
				if id == HALL and int(minimum) > index:
					return {"error": "Hall prerequisite exceeds current town level."}
			if id == HALL and index == 0 and not levels[index]["requires"].is_empty():
				return {"error": "Founding must not require another building."}
	return {"data": data, "prefabs": assets}


static func choose(choices: Array, seed: String, key: String) -> String:
	var index := (seed + ":" + key).sha256_text().substr(0, 8).hex_to_int() % choices.size()
	return str(choices[index])


static func building_prefab(data: Dictionary, id: String, level: int, seed: String) -> String:
	var rule: Dictionary = data["buildings"][id][level - 1]
	return choose(rule.get("prefabs", [rule["prefab"]]), seed, "building:" + id)


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value == int(value) and value >= low and value <= high


# Older catalogs inherit the progression, including catalogs with fewer than
# four Hall levels. Higher levels retain the last style unless authored.
static func validate_roads(root: String, data: Dictionary) -> Dictionary:
	var hall: Variant = data.get("buildings", {}).get(HALL)
	if not hall is Array or hall.is_empty() or hall.size() > 16:
		return {"error": "Invalid Guild Hall levels."}
	var rules: Variant = data.get("roads")
	if not data.has("roads"):
		rules = []
		for i in range(hall.size()):
			var style: Dictionary = DEFAULT_ROADS[mini(i, DEFAULT_ROADS.size() - 1)].duplicate()
			# External workspaces created before road styles lack the new
			# sample tiles; retain usable dirt/stone until they are added.
			if not FileAccess.file_exists(root.path_join(style.material)):
				style.material = DEFAULT_ROADS[0 if i < 2 else 2].material
			rules.append(style)
	if not rules is Array or rules.size() != hall.size():
		return {"error": "Road styles must match Guild Hall levels."}
	var previous := 3
	for rule in rules:
		if not rule is Dictionary or not _integer(rule.get("width"), 3, 5) or int(rule.width) not in [3, 5] or int(rule.width) < previous:
			return {"error": "Road widths must be 3 or 5 and cannot decrease."}
		previous = int(rule.width)
		var reference: Variant = rule.get("material")
		if not JsonFile.valid_reference(reference, "voxels"):
			return {"error": "Invalid road material."}
		var material := JsonFile.read(root.path_join(reference))
		var voxel: Variant = material.get("data")
		if not voxel is Dictionary or voxel.get("id") != reference.get_file().get_basename() or voxel.get("shape") != "shapes/cube.json" or voxel.has("trigger") or Voxel.resolve_geometry(root, voxel).has("error"):
			return {"error": "Road material must be a valid solid cube: " + reference}
		for binding in voxel.slots.values():
			if binding.opacity != 1:
				return {"error": "Road material must be opaque."}
	return {"data": rules}


static func road_style(rules: Array, level: int) -> Dictionary:
	if level <= 0 or rules.is_empty():
		return DEFAULT_ROADS[0].duplicate()
	return rules[mini(level - 1, rules.size() - 1)].duplicate()
