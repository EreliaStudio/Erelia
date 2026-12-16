extends SceneTree

const Definition = preload("res://applications/server/world/city_definition.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")


func _initialize() -> void:
	var loaded := Definition.load_file("res://content")
	if loaded.has("error"):
		_fail(str(loaded["error"]))
		return
	var rules: Dictionary = loaded["data"]
	var legacy := {"version": 1, "buildings": {"guild-hall": {"level": 2, "position": [100, 100]}, "forge": {"level": 1, "position": [168, 100]}}}
	var migrated := State.restore(legacy)
	if migrated.get("version") != 2 or State.rectangle(migrated["buildings"]["guild-hall"], Layout.HALL_SIZE).get_center() != Vector2i(132, 116) or State.rectangle(migrated["buildings"]["forge"], Layout.BUILDING_SIZE).get_center() != Vector2i(184, 116) or State.level(migrated, "guild-hall") != 2:
		_fail("legacy parcel centers and levels")
		return
	if State.restore(migrated) != migrated or legacy["version"] != 1:
		_fail("migration is idempotent and does not mutate input")
		return
	for id in rules["buildings"]:
		var parcel := Layout.HALL_SIZE if id == Definition.HALL else Layout.BUILDING_SIZE
		for entry in rules["buildings"][id]:
			var prefab: Dictionary = loaded["prefabs"][entry["prefab"]]
			if int(prefab["size"][0]) != parcel.x or int(prefab["size"][2]) != parcel.y:
				_fail("compact authored dimensions: " + id)
				return
			for marker in prefab.get("markers", {}).values():
				for cell in prefab["cells"]:
					if cell["position"] == marker and cell["voxel"] != "air":
						_fail("blocked marker: " + id)
						return
	if not _specialized_catalogs(rules):
		_fail("per-world progression catalogs")
		return
	var state := State.initial()
	var hall := Rect2i(128, 128, 32, 32)
	var bounds := Rect2i(0, 0, 320, 320)
	if not State.construct(state, rules, hall, bounds, "forge").has("error"):
		_fail("cannot build before founding")
		return
	var funded := State.construct(state, rules, hall, bounds, Definition.HALL)
	if funded.has("error") or not state["buildings"].is_empty():
		_fail("free founding returns a separate candidate")
		return
	state = funded["state"]
	if State.level(state, Definition.HALL) != 1 or State.rectangle(state["buildings"][Definition.HALL], Layout.HALL_SIZE) != hall:
		_fail("central Hall")
		return
	if not State.construct(state, rules, hall, bounds, Definition.HALL).has("error"):
		_fail("required buildings before upgrading")
		return
	for id in ["workshop", "forge", "mage-tower"]:
		var result := State.construct(state, rules, hall, bounds, id)
		if result.has("error"):
			_fail("one-click building completion")
			return
		state = result["state"]
	var forge: Array = state["buildings"]["forge"]["position"].duplicate()
	if not State.construct(state, rules, hall, bounds, "forge").has("error"):
		_fail("cannot exceed Hall level")
		return
	var upgrade := State.construct(state, rules, hall, bounds, Definition.HALL)
	if upgrade.has("error"):
		_fail("Hall upgrade after prerequisites")
		return
	upgrade = State.construct(upgrade["state"], rules, hall, bounds, "forge")
	if upgrade.has("error") or upgrade["state"]["buildings"]["forge"]["position"] != forge:
		_fail("upgrade preserves parcel")
		return
	state = JSON.parse_string(JSON.stringify(upgrade["state"]))
	if State.level(state, "forge") != 2:
		_fail("JSON round trip")
		return
	var blocked := State.construct(funded["state"], rules, hall, hall, "forge")
	if blocked.get("error") != "no_available_parcel" or funded["state"]["buildings"].has("forge"):
		_fail("failed placement does not mutate")
		return
	rules["buildings"]["forge"][1]["cost"] = {"wood": 10}
	if State.construction_error(state, rules, "forge") != "maximum_level":
		_fail("maximum level")
		return
	var before_upgrade := State.construct(funded["state"], rules, hall, bounds, "forge")
	if before_upgrade.has("error"):
		_fail("other levels remain free")
		return
	rules["buildings"]["workshop"][0]["cost"] = {"wood": 1}
	if State.construction_error(funded["state"], rules, "workshop") != "inventory_not_available":
		_fail("nonfree project cannot bypass inventory")
		return
	var admin := State.set_level(funded["state"], rules, hall, bounds, "forge", 2)
	if admin.has("error") or State.level(admin["state"], "forge") != 2:
		_fail("admin bypasses progression")
		return
	var position: Array = admin["state"]["buildings"]["forge"]["position"]
	var downgraded := State.set_level(admin["state"], rules, hall, bounds, "forge", 1)
	if downgraded.has("error") or downgraded["state"]["buildings"]["forge"]["position"] != position:
		_fail("admin downgrade preserves parcel")
		return
	if State.set_level(admin["state"], rules, hall, bounds, "forge", 3).get("error") != "invalid_level" or State.set_level(admin["state"], rules, hall, bounds, "missing", 1).get("error") != "unknown_building":
		_fail("admin validates requested level and ID")
		return
	if State.destroy(admin["state"], rules, Definition.HALL).get("error") != "hall_has_other_buildings":
		_fail("no implicit destruction")
		return
	var removed := State.destroy(downgraded["state"], rules, "forge")
	if removed.has("error") or State.level(removed["state"], "forge") != 0:
		_fail("admin destroys selected building")
		return
	var draft: Dictionary = admin["state"]
	draft["road_history"] = {"profiles": [[10, 12, 8, 0, 4, 8]], "routes": [{"centers": [[10, 12]]}]}
	var saved := State.snapshot(draft)
	var history: Dictionary = saved["road_history"]
	draft["road_history"]["profiles"][0][0] = 99
	draft["buildings"]["forge"]["level"] = 1
	if not is_same(saved, State.snapshot(saved)) or State.level(saved, "forge") != 2 or history["profiles"][0][0] != 10:
		_fail("publish a single isolated city snapshot")
		return
	if not saved["buildings"]["forge"]["position"].is_read_only() or not history["profiles"][0].is_read_only() or not history["routes"][0]["centers"][0].is_read_only():
		_fail("freeze nested city and route records")
		return
	var edited: Dictionary = State.set_level(saved, rules, hall, bounds, "forge", 1)["state"]
	var destroyed: Dictionary = State.destroy(saved, rules, "forge")["state"]
	if State.level(saved, "forge") != 2 or State.level(edited, "forge") != 1 or State.level(destroyed, "forge") != 0:
		_fail("construction and destruction preserve published buildings")
		return
	if not is_same(State.snapshot(edited)["road_history"], history) or not is_same(destroyed["road_history"], history):
		_fail("carry immutable road data across city edits")
		return
	print("CITY_STATE_TEST_PASSED")
	quit(0)


func _specialized_catalogs(defaults: Dictionary) -> bool:
	var smith := Definition.for_world("res://content", {"city_definition": "cities/smithing.json"})
	var arcane := Definition.for_world("res://content", {"city_definition": "cities/arcane.json"})
	if smith.has("error") or arcane.has("error"):
		return false
	var a: Dictionary = smith["data"]
	var b: Dictionary = arcane["data"]
	var hall := Rect2i(128, 128, 32, 32)
	var bounds := Rect2i(0, 0, 320, 320)
	var state: Dictionary = State.set_level(State.initial(), a, hall, bounds, Definition.HALL, 4)["state"]
	var result := State.set_level(state, a, hall, bounds, "forge", 3)
	if result.has("error") or State.construction_error(result["state"], a, "forge") != "":
		return false
	var upgrade := State.construct(result["state"], a, hall, bounds, "forge")
	if upgrade.has("error") or State.level(upgrade["state"], "forge") != 4:
		return false
	if State.set_level(state, b, hall, bounds, "forge", 3).get("error") != "invalid_level":
		return false
	if State.set_level(state, defaults, hall, bounds, "forge", 3).get("error") != "invalid_level":
		return false
	if State.compatible(upgrade["state"], b) or not State.compatible(upgrade["state"], a):
		return false
	return State.set_level(state, a, hall, bounds, "mage-tower", 3).get("error") == "invalid_level" and not State.set_level(state, b, hall, bounds, "mage-tower", 4).has("error")


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
