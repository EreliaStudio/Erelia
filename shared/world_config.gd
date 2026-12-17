extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")


static func create(id: String, label: String) -> Dictionary:
	return {"version": 1, "id": id, "name": label, "seed": "", "generator": "flat",
		"size": [256, 128, 256], "biomes": [], "prefabs": {},
		"minor_dungeons": [], "grand_dungeon": ""}


static func validate(data: Variant) -> String:
	if not data is Dictionary or data.get("version") != 1 or data.size() != (11 if data.get("generator") == "floating" else 10) + int(data.has("city_prefabs")) + int(data.has("city_definition")) + int(data.has("camps")) + int(data.has("camp_definition")):
		return "Invalid World configuration schema."
	if not JsonFile.valid_id(data.get("id")) or not JsonFile.valid_name(data.get("name")):
		return "Invalid World ID or name."
	if not data.get("seed") is String or data["seed"].length() > 128:
		return "Invalid fixed seed."
	if not data.get("generator") in ["flat", "biome", "floating"]:
		return "Unknown generator."
	var size: Variant = data.get("size")
	if not size is Array or size.size() != 3:
		return "Expected three world dimensions."
	for dimension in size:
		if not (dimension is int or dimension is float) or dimension != int(dimension) or dimension < 1 or dimension > 65536:
			return "Dimensions must be integers between 1 and 65536."
	if size[1] > 256 or not (data.get("camps", 0) is int or data.get("camps", 0) is float) or data.get("camps", 0) != int(data.get("camps", 0)) or int(data.get("camps", 0)) < 0 or int(data.get("camps", 0)) > 64:
		return "Invalid world height or camp count."
	if data["generator"] == "floating":
		var island_error := validate_islands(data.get("islands"), size)
		if not island_error.is_empty():
			return island_error
	if not _references(data.get("biomes"), "biomes") or not _references(data.get("minor_dungeons"), "dungeons"):
		return "Invalid biome or minor dungeon references."
	if data["generator"] == "floating" and data["biomes"].is_empty():
		return "Floating worlds require at least one biome."
	if not data.get("prefabs") is Dictionary:
		return "Expected prefab lists by biome."
	for biome in data["prefabs"]:
		if not biome in data["biomes"] or not _references(data["prefabs"][biome], "prefabs"):
			return "Invalid prefab mapping for biome " + str(biome)
	if data.get("grand_dungeon") != "" and not JsonFile.valid_reference(data.get("grand_dungeon"), "dungeons"):
		return "Invalid Grand Dungeon reference."
	if data.has("camp_definition") and not JsonFile.valid_reference(data["camp_definition"], "camps"):
		return "Invalid camp definition reference."
	if data.has("city_definition") and not JsonFile.valid_reference(data["city_definition"], "cities"):
		return "Invalid city definition reference."
	if data.has("city_prefabs"):
		return validate_city_prefabs(data["city_prefabs"])
	return ""


static func validate_city_prefabs(value: Variant) -> String:
	if not value is Dictionary:
		return "Expected city prefab catalog."
	for key in value:
		if key not in ["buildings", "walls"]:
			return "Unknown city prefab category."
	var buildings: Variant = value.get("buildings", {})
	if not buildings is Dictionary:
		return "Expected building prefab lists."
	for id in buildings:
		if not JsonFile.valid_id(id) or not buildings[id] is Array or buildings[id].is_empty():
			return "Invalid building prefab levels."
		for choices in buildings[id]:
			if not _references(choices, "prefabs") or choices.is_empty():
				return "Invalid building prefab choices."
	var walls: Variant = value.get("walls", [])
	if not walls is Array:
		return "Expected wall prefab levels."
	for level in walls:
		if not level is Dictionary:
			return "Expected wall module choices."
		for kind in level:
			if kind not in ["corner", "straight", "joint", "gate"] or not _references(level[kind], "prefabs") or level[kind].is_empty():
				return "Invalid wall module choices."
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


static func island_defaults() -> Dictionary:
	return {"count": 1, "altitude": 48, "depth": 32, "relief": 12, "roughness": 0.18}


static func validate_islands(value: Variant, size: Array) -> String:
	if not value is Dictionary or value.size() != 5 + int(value.has("outline")) or value.get("outline", "classic") not in ["classic", "coastal"]:
		return "Expected floating island settings."
	for key in ["count", "altitude", "depth", "relief"]:
		var number: Variant = value.get(key)
		if not (number is int or number is float) or not is_finite(float(number)) or number != int(number):
			return "Island settings must be integers."
	var count := int(value["count"])
	if count < 1 or count > 9:
		return "Island count must be between 1 and 9."
	var grid := ceili(sqrt(float(count)))
	if mini(int(size[0]), int(size[2])) < grid * 32:
		return "Each island needs at least 32 x 32 voxels of world space."
	if value["depth"] < 2 or value["altitude"] < value["depth"] + 4 or value["relief"] < 0 or value["relief"] > 128 or value["altitude"] + value["relief"] + 16 >= int(size[1]):
		return "Island altitude must leave room for the underside and relief."
	var roughness: Variant = value.get("roughness")
	if not (roughness is int or roughness is float) or not is_finite(float(roughness)) or roughness < 0 or roughness > 0.35:
		return "Island contour roughness must be 0–0.35."
	return ""
