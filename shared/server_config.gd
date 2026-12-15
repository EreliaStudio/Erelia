extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Worlds = preload("res://shared/world_config.gd")
const DEFAULT_PATH := "res://content/servers/official.json"


static func defaults() -> Dictionary:
	return {"version": 2, "seed": "", "floor_count": 3, "worlds_between_cities": 2}


static func flags(city: bool, world: Dictionary) -> Dictionary:
	return {"city": city, "minor_dungeons": not world["minor_dungeons"].is_empty(),
		"grand_dungeon": true, "enemy_camps": int(world.get("camps", 0)) > 0, "outposts": false}


static func validate(data: Variant) -> String:
	if not data is Dictionary or data.size() != 4 + int(data.has("city_definitions")) or data.get("version") != 2 or not data.get("seed") is String or data["seed"].length() > 128:
		return "Invalid progression policy."
	if not _integer(data.get("floor_count"), 1, 12) or not _integer(data.get("worlds_between_cities"), 0, 100):
		return "Invalid floor count or city interval."
	var cities: Variant = data.get("city_definitions", {})
	if not cities is Dictionary:
		return "Expected city definitions by floor."
	for id in cities:
		if not id is String or not id.begins_with("world-") or not id.substr(6).is_valid_int():
			return "Invalid city floor."
		var floor := int(id.substr(6))
		if id != "world-%d" % floor or floor < 1 or floor > int(data["floor_count"]) or (floor - 1) % (int(data["worlds_between_cities"]) + 1) != 0:
			return "City definition must target a city floor."
		if not JsonFile.valid_reference(cities[id], "cities"):
			return "Invalid city definition reference."
	return ""


static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and value >= minimum and value <= maximum and value == int(value)


static func load_file(path: String) -> Dictionary:
	var result := JsonFile.read(path)
	if result.has("error"):
		return result
	var error := validate(result["data"])
	return result if error.is_empty() else {"error": error}


static func save_file(path: String, data: Dictionary) -> String:
	var error := validate(data)
	return JsonFile.write(path, data) if error.is_empty() else error


static func compose(path: String, host_seed: String, existing: Dictionary) -> Dictionary:
	var loaded := load_file(path)
	if loaded.has("error"):
		return loaded
	var policy: Dictionary = loaded["data"]
	var seed: String = policy["seed"] if not policy["seed"].is_empty() else host_seed
	if seed.is_empty():
		return {"error": "Missing server seed."}
	# A persisted plan is authoritative. New assets affect new servers only.
	if existing.has("plan"):
		var plan: Dictionary = existing["plan"]
		if plan.get("policy") != policy:
			return {"error": "Progression policy changed for an existing server. A new database is required."}
		var error := validate_plan(plan)
		if not error.is_empty():
			return {"error": error}
		return {"worlds": plan["worlds"], "seed": seed, "plan": plan}
	var folder := path.get_base_dir().get_base_dir().path_join("worlds")
	var names := DirAccess.get_files_at(folder)
	names.sort()
	var pool: Array[Dictionary] = []
	var by_id: Dictionary = {}
	for filename in names:
		if not filename.ends_with(".json"):
			continue
		var loaded_world := Worlds.load_file(folder.path_join(filename))
		if loaded_world.has("error"):
			return loaded_world
		var world: Dictionary = loaded_world["data"]
		pool.append(world)
		by_id[world["id"]] = world
	if pool.is_empty():
		return {"error": "At least one World definition is required."}
	var resolved: Array = []
	var previous: Array = existing.get("unlocked", [])
	if previous.size() > int(policy["floor_count"]):
		return {"error": "Floor count would discard unlocked floors."}
	for index in range(int(policy["floor_count"])):
		var id := "world-%d" % (index + 1)
		var city := index % (int(policy["worlds_between_cities"]) + 1) == 0
		var draw := JSON.stringify([seed, id, "world-selection-v1"]).sha256_text().substr(0, 8).hex_to_int()
		var world: Dictionary = pool[draw % pool.size()]
		# v0.0.3 used floor IDs as template IDs; keep the unlocked prefix
		# during migration. There was no generated terrain in that release.
		if index < previous.size():
			if previous[index] != id or not by_id.has(id):
				return {"error": "Cannot migrate existing floor " + str(previous[index])}
			world = by_id[id]
		var definitions: Dictionary = policy.get("city_definitions", {})
		if definitions.has(id):
			world = world.duplicate(true)
			world["city_definition"] = definitions[id]
			# An explicit floor catalog is authoritative for both rules and assets.
			world.erase("city_prefabs")
		resolved.append({"id": id, "name": world["name"], "definition": world, "features": flags(city, world)})
	var plan := {"policy": policy, "worlds": resolved}
	return {"worlds": resolved, "seed": seed, "plan": plan}


static func validate_plan(plan: Dictionary) -> String:
	var policy: Variant = plan.get("policy")
	var error := validate(policy)
	if not error.is_empty():
		return error
	var worlds: Variant = plan.get("worlds")
	if not worlds is Array or worlds.size() != int(policy["floor_count"]):
		return "Invalid saved floor plan."
	for index in range(worlds.size()):
		var item: Variant = worlds[index]
		if not item is Dictionary or item.get("id") != "world-%d" % (index + 1):
			return "Invalid saved floor identity."
		error = Worlds.validate(item.get("definition"))
		if not error.is_empty():
			return error
		var city := index % (int(policy["worlds_between_cities"]) + 1) == 0
		var definitions: Dictionary = policy.get("city_definitions", {})
		if definitions.has(item["id"]) and item["definition"].get("city_definition") != definitions[item["id"]]:
			return "Invalid saved city definition."
		if item.get("name") != item["definition"]["name"] or item.get("features") != flags(city, item["definition"]):
			return "Invalid saved floor configuration."
	return ""
