extends RefCounted

const Layout = preload("res://applications/server/world/city_layout.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")


static func initial() -> Dictionary:
	return {"version": 1, "buildings": {}, "projects": {}}


static func level(state: Dictionary, id: String) -> int:
	return int(state["buildings"].get(id, {}).get("level", 0))


# Pure planning operation. The caller must debit actual inventory and persist
# the candidate in one transaction before publishing it to observers.
# Never expose this as a network endpoint accepting invented resources.
static func contribute(state: Dictionary, definition: Dictionary, hall: Rect2i, bounds: Rect2i, id: String, resource: String, quantity: int) -> Dictionary:
	var catalog: Dictionary = definition["buildings"]
	if not catalog.has(id) or quantity <= 0:
		return {"error": "invalid_contribution"}
	var current := level(state, id)
	var target := current + 1
	var levels: Array = catalog[id]
	if target > levels.size():
		return {"error": "maximum_level"}
	if id != Definition.HALL and target > level(state, Definition.HALL):
		return {"error": "hall_level_required"}
	var rule: Dictionary = levels[current]
	for prerequisite in rule["requires"]:
		if level(state, prerequisite) < int(rule["requires"][prerequisite]):
			return {"error": "missing_prerequisite"}
	if not rule["cost"].has(resource):
		return {"error": "unexpected_resource"}
	var candidate := state.duplicate(true)
	var projects: Dictionary = candidate["projects"]
	var paid: Dictionary = projects.get(id, {})
	var accepted := mini(quantity, int(rule["cost"][resource]) - int(paid.get(resource, 0)))
	if accepted <= 0:
		return {"error": "resource_already_funded"}
	paid[resource] = int(paid.get(resource, 0)) + accepted
	projects[id] = paid
	for key in rule["cost"]:
		if int(paid.get(key, 0)) < int(rule["cost"][key]):
			return {"state": candidate, "accepted": accepted, "completed": false}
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
		buildings[id] = {"level": target, "position": [parcel.position.x, parcel.position.y]}
	else:
		buildings[id]["level"] = target
	projects.erase(id)
	return {"state": candidate, "accepted": accepted, "completed": true}


static func rectangle(building: Dictionary, size: Vector2i) -> Rect2i:
	var position: Array = building["position"]
	return Rect2i(Vector2i(int(position[0]), int(position[1])), size)
