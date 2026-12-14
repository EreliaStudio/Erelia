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
	var state := State.initial()
	var hall := Rect2i(128, 128, 64, 32)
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
	print("CITY_STATE_TEST_PASSED")
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
