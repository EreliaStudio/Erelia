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
	if not State.contribute(state, rules, hall, bounds, "forge", "wood", 1).has("error"):
		_fail("cannot build before founding")
		return
	var first := State.contribute(state, rules, hall, bounds, Definition.HALL, "wood", 3)
	if first.has("error") or first["completed"] or first["accepted"] != 3 or not state["projects"].is_empty():
		_fail("partial funding is a separate candidate")
		return
	var funded := State.contribute(first["state"], rules, hall, bounds, Definition.HALL, "wood", 99)
	if funded.has("error") or not funded["completed"] or funded["accepted"] != 7:
		_fail("clamped contribution and founding")
		return
	state = funded["state"]
	if State.level(state, Definition.HALL) != 1 or State.rectangle(state["buildings"][Definition.HALL], Layout.HALL_SIZE) != hall:
		_fail("central Hall")
		return
	if not State.contribute(state, rules, hall, bounds, Definition.HALL, "wood", 20).has("error"):
		_fail("required buildings before upgrading")
		return
	for id in ["workshop", "forge", "mage-tower"]:
		var result := State.contribute(state, rules, hall, bounds, id, "wood", 10)
		if result.has("error") or not result["completed"]:
			_fail("building completion")
			return
		state = result["state"]
	var forge: Array = state["buildings"]["forge"]["position"].duplicate()
	if not State.contribute(state, rules, hall, bounds, "forge", "wood", 20).has("error"):
		_fail("cannot exceed Hall level")
		return
	var upgrade := State.contribute(state, rules, hall, bounds, Definition.HALL, "wood", 20)
	if upgrade.has("error") or not upgrade["completed"]:
		_fail("Hall upgrade after prerequisites")
		return
	upgrade = State.contribute(upgrade["state"], rules, hall, bounds, "forge", "wood", 20)
	if upgrade.has("error") or not upgrade["completed"] or upgrade["state"]["buildings"]["forge"]["position"] != forge:
		_fail("upgrade preserves parcel")
		return
	state = JSON.parse_string(JSON.stringify(upgrade["state"]))
	if State.level(state, "forge") != 2:
		_fail("JSON round trip")
		return
	var blocked := State.contribute(funded["state"], rules, hall, hall, "forge", "wood", 10)
	if blocked.get("error") != "no_available_parcel" or funded["state"]["buildings"].has("forge"):
		_fail("failed placement does not consume or mutate")
		return
	print("CITY_STATE_TEST_PASSED")
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
