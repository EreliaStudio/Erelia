extends SceneTree

const Registry = preload("res://applications/server/world/world_registry.gd")
const CityCommands = preload("res://applications/server/city_commands.gd")
const Commands = preload("res://applications/server/commands.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const CONFIG := "res://content/servers/official.json"

var _commands: Commands
var _path := ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_path = "user://city-admin-test-%d.sqlite3" % Time.get_ticks_usec()
	var worlds := Registry.new()
	if worlds.initialize(CONFIG, _path, "city-admin-test", "city-admin-test") != OK:
		_fail("initialize")
		return
	if await worlds.join("admin", "Admin") != OK or await worlds.join("ordinary", "Ordinary") != OK:
		_fail("authenticated accounts")
		return
	var city_commands := CityCommands.new(worlds, "res://content", "admin")
	_commands = Commands.new(func() -> PackedStringArray: return PackedStringArray())
	_commands.register("cityManager", city_commands.execute)
	if _error(await _command("ordinary", "setLevel guild-hall 1")) != "permission_denied":
		_fail("non-admin denied")
		return
	if _error(await _command("admin", "setLevel guild-hall 3")) != "invalid_level":
		_fail("invalid level")
		return
	if _error(await _command("admin", "setLevel absent 1")) != "unknown_building":
		_fail("invalid building")
		return
	if _error(await _command("admin", "list world-2")) != "unknown_city" or _error(await _command("admin", "list missing")) != "unknown_city":
		_fail("invalid city")
		return
	if not (await _command("admin", "setLevel guild-hall 1"))["ok"]:
		_fail("default city")
		return
	if not (await _command("admin", "setLevel forge 2 world-1"))["ok"]:
		_fail("explicit city and administrative level")
		return
	var saved := worlds.world("world-1").city_state
	if not saved.is_read_only() or not saved["road_history"].is_read_only() or not is_same(saved, worlds._state.city_state("world-1")):
		_fail("publish the committed city without copying roads")
		return
	var parcel := State.rectangle(saved["buildings"]["forge"], Layout.BUILDING_SIZE)
	if not (await _command("admin", "setLevel forge 1"))["ok"]:
		_fail("downgrade")
		return
	var restored := Registry.new()
	if restored.initialize(CONFIG, _path, "city-admin-test", "city-admin-test") != OK:
		_fail("restart")
		return
	var state: Dictionary = restored.world("world-1").city_state
	if not state.is_read_only() or State.level(saved, "forge") != 2 or State.level(state, "forge") != 1 or State.rectangle(state["buildings"]["forge"], Layout.BUILDING_SIZE) != parcel:
		_fail("persisted level and parcel")
		return
	if not (await _command("admin", "destroy forge"))["ok"] or State.level(worlds.world("world-1").city_state, "forge") != 0:
		_fail("destroy")
		return
	if _error(await _command("admin", "destroy forge")) != "building_not_constructed":
		_fail("already destroyed")
		return
	print("CITY_COMMANDS_TEST_PASSED")
	_cleanup()
	quit(0)


func _command(account: String, args: String) -> Dictionary:
	return await _commands.execute(account, "test", {"text": "/cityManager " + args})


func _error(response: Dictionary) -> String:
	return str(response.get("error", {}).get("code", ""))


func _cleanup() -> void:
	if not _path.is_empty():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(_path))


func _fail(reason: String) -> void:
	push_error("City command test: " + reason)
	_cleanup()
	quit(1)
