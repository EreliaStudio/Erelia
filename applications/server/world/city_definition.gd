extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const HALL := "guild-hall"


static func load_file(root: String) -> Dictionary:
	var loaded := JsonFile.read(root.path_join("cities/default.json"))
	if loaded.has("error"):
		return loaded
	var data: Variant = loaded["data"]
	if not data is Dictionary or data.get("version") != 1 or not data.get("buildings") is Dictionary:
		return {"error": "Invalid town definition."}
	var buildings: Dictionary = data["buildings"]
	if not buildings.has(HALL):
		return {"error": "Missing Guild Hall."}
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
		var parcel := Layout.HALL_SIZE if id == HALL else Layout.BUILDING_SIZE
		for level in levels:
			if not level is Dictionary or not level.get("requires") is Dictionary or not level.get("cost") is Dictionary:
				return {"error": "Invalid level definition."}
			for resource in level["cost"]:
				if not JsonFile.valid_id(resource) or not _integer(level["cost"][resource], 1, 1000000):
					return {"error": "Invalid construction cost."}
			var reference: String = str(level.get("prefab", ""))
			var prefab := Prefab.load_file(root, reference)
			if prefab.has("error") or not Layout.fits_prefab(parcel, prefab.get("data", {})):
				return {"error": "Prefab exceeds parcel: " + reference}
			for marker in interactions.get(id, {}):
				if not prefab["data"].get("markers", {}).has(marker):
					return {"error": "Missing building interaction marker: " + reference}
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


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value == int(value) and value >= low and value <= high
