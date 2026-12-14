extends RefCounted

const Layout = preload("res://applications/server/world/city_layout.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")


static func initial() -> Dictionary:
	return {"version": 1, "buildings": {}}


static func level(state: Dictionary, id: String) -> int:
	return int(state["buildings"].get(id, {}).get("level", 0))


static func construction_error(state: Dictionary, definition: Dictionary, id: String) -> String:
	var catalog: Dictionary = definition["buildings"]
	if not catalog.has(id):
		return "unknown_building"
	var current := level(state, id)
	var levels: Array = catalog[id]
	if current >= levels.size():
		return "maximum_level"
	if id != Definition.HALL and current + 1 > level(state, Definition.HALL):
		return "hall_level_required"
	var rule: Dictionary = levels[current]
	for prerequisite in rule["requires"]:
		if level(state, prerequisite) < int(rule["requires"][prerequisite]):
			return "missing_prerequisite"
	if not rule["cost"].is_empty():
		return "inventory_not_available"
	return ""


# Cost-free construction is an explicit content rule, not an inventory bypass.
# Return a candidate; only publish after successful persistent storage.
static func construct(state: Dictionary, definition: Dictionary, hall: Rect2i, bounds: Rect2i, id: String) -> Dictionary:
	var error := construction_error(state, definition, id)
	if not error.is_empty():
		return {"error": error}
	var current := level(state, id)
	var candidate := state.duplicate(true)
	var buildings: Dictionary = candidate["buildings"]
	if current == 0:
		var parcel := hall
		if id != Definition.HALL:
			var occupied: Array[Rect2i] = []
			for existing in buildings:
				if existing != Definition.HALL:
					occupied.append(rectangle(buildings[existing], Layout.BUILDING_SIZE))
			parcel = Layout.find_site(hall, occupied, bounds, 32)
		if not parcel.has_area() or not bounds.encloses(parcel):
			return {"error": "no_available_parcel"}
		buildings[id] = {"level": 1, "position": [parcel.position.x, parcel.position.y]}
	else:
		buildings[id]["level"] = current + 1
	return {"state": candidate}


static func rectangle(building: Dictionary, size: Vector2i) -> Rect2i:
	var position: Array = building["position"]
	return Rect2i(Vector2i(int(position[0]), int(position[1])), size)
