extends RefCounted

const Layout = preload("res://applications/server/world/city_layout.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")


static func initial() -> Dictionary:
	return {"version": 2, "buildings": {}}


# Published city data is JSON. Godot only locks the outer container, so
# lock nested road rows and building positions before sharing with workers.
static func freeze(value: Variant) -> void:
	if value is Dictionary:
		if value.is_read_only():
			return
		for key in value:
			freeze(value[key])
		value.make_read_only()
	elif value is Array:
		if value.is_read_only():
			return
		for child in value:
			if child is Array or child is Dictionary:
				freeze(child)
		value.make_read_only()


# Edits replace road history as a whole. A published road network can
# contain tens of thousands of rows and never needs to be copied per edit.
static func _editable(state: Dictionary) -> Dictionary:
	var history: Variant = state.get("road_history")
	if not history is Dictionary or not history.is_read_only():
		return state.duplicate(true)
	var fields := state.duplicate()
	fields.erase("road_history")
	fields = fields.duplicate(true)
	fields["road_history"] = history
	return fields


static func snapshot(state: Dictionary) -> Dictionary:
	if state.is_read_only():
		return state
	var copy := _editable(state)
	freeze(copy)
	return copy


# Version one stored the top-left of larger parcels. Shrink around their
# existing centers without losing completed projects or shifting the Hall.
static func restore(value: Variant) -> Dictionary:
	if not value is Dictionary or not value.get("buildings") is Dictionary:
		return {}
	if value.get("version") == 2:
		return value
	if value.get("version") != 1:
		return {}
	var state: Dictionary = value.duplicate(true)
	for id in state["buildings"]:
		var building: Variant = state["buildings"][id]
		if not building is Dictionary or not building.get("position") is Array or building["position"].size() != 2:
			return {}
		var position: Array = building["position"]
		var offset := Vector2i(16, 0) if id == Definition.HALL else Vector2i(8, 8)
		building["position"] = [int(position[0]) + offset.x, int(position[1]) + offset.y]
	state["version"] = 2
	return state


# Reject saved states that no longer fit their authored city catalog.
static func compatible(state: Dictionary, definition: Dictionary) -> bool:
	if state.is_empty():
		return true
	var buildings: Variant = state.get("buildings")
	if not buildings is Dictionary:
		return false
	if not buildings.is_empty() and not buildings.has(Definition.HALL):
		return false
	for id in buildings:
		if not definition["buildings"].has(id) or not buildings[id] is Dictionary:
			return false
		var value: Variant = buildings[id].get("level")
		if not (value is int or value is float) or not is_finite(float(value)) or value != int(value) or value < 1 or value > definition["buildings"][id].size():
			return false
	return true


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
static func construct(state: Dictionary, definition: Dictionary, hall: Rect2i, bounds: Rect2i, id: String, terrain_cost: Callable = Callable(), street_gap: int = 4) -> Dictionary:
	var error := construction_error(state, definition, id)
	if not error.is_empty():
		return {"error": error}
	return set_level(state, definition, hall, bounds, id, level(state, id) + 1, terrain_cost, street_gap)


# Administrative edits bypass economic rules but not structural placement.
static func set_level(state: Dictionary, definition: Dictionary, hall: Rect2i, bounds: Rect2i, id: String, target: int, terrain_cost: Callable = Callable(), street_gap: int = 4) -> Dictionary:
	var catalog: Dictionary = definition["buildings"]
	if not catalog.has(id):
		return {"error": "unknown_building"}
	if target < 1 or target > catalog[id].size():
		return {"error": "invalid_level"}
	if id != Definition.HALL and level(state, Definition.HALL) == 0:
		return {"error": "hall_not_constructed"}
	var current := level(state, id)
	var candidate := _editable(state)
	var buildings: Dictionary = candidate["buildings"]
	if current == 0:
		var parcel := hall
		if id != Definition.HALL:
			var occupied: Array[Rect2i] = []
			for existing in buildings:
				if existing != Definition.HALL:
					occupied.append(rectangle(buildings[existing], Layout.BUILDING_SIZE))
			parcel = Layout.find_site(hall, occupied, bounds, street_gap, terrain_cost)
		if not parcel.has_area() or not bounds.encloses(parcel):
			return {"error": "no_available_parcel"}
		buildings[id] = {"level": target, "position": [parcel.position.x, parcel.position.y]}
	else:
		buildings[id]["level"] = target
	return {"state": candidate}


static func destroy(state: Dictionary, definition: Dictionary, id: String) -> Dictionary:
	if not definition["buildings"].has(id):
		return {"error": "unknown_building"}
	if not state["buildings"].has(id):
		return {"error": "building_not_constructed"}
	if id == Definition.HALL and state["buildings"].size() > 1:
		return {"error": "hall_has_other_buildings"}
	var candidate := _editable(state)
	candidate["buildings"].erase(id)
	return {"state": candidate}


static func rectangle(building: Dictionary, size: Vector2i) -> Rect2i:
	var position: Array = building["position"]
	return Rect2i(Vector2i(int(position[0]), int(position[1])), size)
