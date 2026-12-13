extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Worlds = preload("res://shared/world_config.gd")
const DEFAULT_PATH := "res://content/servers/official.json"
const FEATURES := ["city", "minor_dungeons", "grand_dungeon", "enemy_camps", "outposts"]


static func floor(id: String, world: String) -> Dictionary:
	return {"id": id, "world": world, "features": {"city": false, "minor_dungeons": false,
		"grand_dungeon": true, "enemy_camps": false, "outposts": false}}


static func validate(data: Variant) -> String:
	if not data is Dictionary or data.size() != 3 or data.get("version") != 1 or not data.get("seed") is String or data["seed"].length() > 128:
		return "Invalid Server configuration schema."
	var floors: Variant = data.get("floors")
	if not floors is Array or floors.is_empty() or floors.size() > 12:
		return "Expected 1 to 12 floors."
	var ids: Dictionary = {}
	for entry in floors:
		if not entry is Dictionary or entry.size() != 3 or not JsonFile.valid_id(entry.get("id")) or not JsonFile.valid_reference(entry.get("world"), "worlds"):
			return "Invalid floor ID or World reference."
		if ids.has(entry["id"]):
			return "Duplicate floor ID: " + entry["id"]
		ids[entry["id"]] = true
		var flags: Variant = entry.get("features")
		if not flags is Dictionary or flags.size() != FEATURES.size():
			return "Invalid feature flags."
		for key in FEATURES:
			if not flags.get(key) is bool:
				return "Invalid feature flag: " + key
	return ""


static func load_file(path: String) -> Dictionary:
	var result := JsonFile.read(path)
	if result.has("error"):
		return result
	var error := validate(result["data"])
	if not error.is_empty():
		return {"error": error}
	var content_root := path.get_base_dir().get_base_dir()
	var resolved: Array = []
	for entry in result["data"]["floors"]:
		var world := Worlds.load_file(content_root.path_join(entry["world"]))
		if world.has("error"):
			return {"error": "%s: %s" % [entry["id"], world["error"]]}
		var item: Dictionary = world["data"]
		var flags: Dictionary = entry["features"]
		if flags["city"] and item["city"].is_empty():
			return {"error": "%s: city requires a City reference." % entry["id"]}
		if flags["minor_dungeons"] and item["minor_dungeons"].is_empty():
			return {"error": "%s: minor dungeons require references." % entry["id"]}
		# Generation assets are not implemented yet; validate authored reference
		# syntax, not the contents of future biome/city/dungeon assets.
		resolved.append({"id": entry["id"], "name": item["name"], "definition": item,
			"features": flags})
	result["worlds"] = resolved
	return result


static func save_file(path: String, data: Dictionary) -> String:
	var error := validate(data)
	if not error.is_empty():
		return error
	# Validate against disk before replacing the server document.
	var content_root := path.get_base_dir().get_base_dir()
	for entry in data["floors"]:
		var world := Worlds.load_file(content_root.path_join(entry["world"]))
		if world.has("error"):
			return world["error"]
		if entry["features"]["city"] and world["data"]["city"].is_empty():
			return "City requires a City reference."
		if entry["features"]["minor_dungeons"] and world["data"]["minor_dungeons"].is_empty():
			return "Minor dungeons require references."
	return JsonFile.write(path, data)
