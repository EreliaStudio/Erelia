extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")


static func create(id: String, label: String) -> Dictionary:
	return {"version": 1, "id": id, "name": label, "seed": "", "generator": "flat",
		"size": [256, 128, 256], "biomes": [], "prefabs": {}, "city": "",
		"minor_dungeons": [], "grand_dungeon": ""}


static func validate(data: Variant) -> String:
	if not data is Dictionary or data.size() != 11 or data.get("version") != 1:
		return "Invalid World configuration schema."
	if not JsonFile.valid_id(data.get("id")) or not JsonFile.valid_name(data.get("name")):
		return "Invalid World ID or name."
	if not data.get("seed") is String or data["seed"].length() > 128:
		return "Invalid fixed seed."
	if not data.get("generator") in ["flat", "biome"]:
		return "Unknown generator."
	var size: Variant = data.get("size")
	if not size is Array or size.size() != 3:
		return "Expected three world dimensions."
	for dimension in size:
		if not (dimension is int or dimension is float) or dimension != int(dimension) or dimension < 1 or dimension > 65536:
			return "Dimensions must be integers between 1 and 65536."
	if not _references(data.get("biomes"), "biomes") or not _references(data.get("minor_dungeons"), "dungeons"):
		return "Invalid biome or minor dungeon references."
	if not data.get("prefabs") is Dictionary:
		return "Expected prefab lists by biome."
	for biome in data["prefabs"]:
		if not biome in data["biomes"] or not _references(data["prefabs"][biome], "prefabs"):
			return "Invalid prefab mapping for biome " + str(biome)
	if data.get("city") != "" and not JsonFile.valid_reference(data.get("city"), "cities"):
		return "Invalid City reference."
	if data.get("grand_dungeon") != "" and not JsonFile.valid_reference(data.get("grand_dungeon"), "dungeons"):
		return "Invalid Grand Dungeon reference."
	return ""


static func _references(values: Variant, folder: String) -> bool:
	if not values is Array:
		return false
	var seen: Dictionary = {}
	for value in values:
		if not JsonFile.valid_reference(value, folder) or seen.has(value):
			return false
		seen[value] = true
	return true


static func load_file(path: String) -> Dictionary:
	var result := JsonFile.read(path)
	if result.has("error"):
		return result
	var error := validate(result["data"])
	if not error.is_empty():
		return {"error": error}
	if result["data"]["id"] != path.get_file().get_basename():
		return {"error": "World ID must match its filename."}
	return result


static func save_file(path: String, data: Dictionary) -> String:
	var error := validate(data)
	if not error.is_empty():
		return error
	if data["id"] != path.get_file().get_basename():
		return "World ID must match its filename."
	return JsonFile.write(path, data)
