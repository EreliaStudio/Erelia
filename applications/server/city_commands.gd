extends RefCounted

const Protocol = preload("res://shared/protocol.gd")
const Registry = preload("res://applications/server/world/world_registry.gd")
const Definition = preload("res://applications/server/world/city_definition.gd")
const State = preload("res://applications/server/world/city_state.gd")
const Layout = preload("res://applications/server/world/city_layout.gd")
const Streets = preload("res://applications/server/world/city_streets.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const Roads = preload("res://shared/voxel/road_network.gd")

const USAGE := "/cityManager setLevel <buildingId> <level> [cityId] | destroy <buildingId> [cityId] | list [cityId]"

var _worlds: Registry
var _root: String
var _admins: Dictionary = {}
var _definitions: Dictionary = {}
var _planning: Dictionary = {}
const MAX_PLANNING_TASKS := 2


func _init(worlds: Registry, root: String, admin_ids: String) -> void:
	_worlds = worlds
	_root = root
	for value in admin_ids.split(",", false):
		var id := value.strip_edges()
		if not id.is_empty():
			_admins[id] = true


func execute(account_id: String, id: String, arguments: String) -> Dictionary:
	if not _admins.has(account_id):
		return _failure(id, "permission_denied")
	var player := _worlds.player(account_id)
	if player == null:
		return _failure(id, "unknown_player")
	var parts := arguments.split(" ", false)
	if parts.is_empty() or (parts.size() == 1 and parts[0] == "help"):
		return Protocol.response(id, {"text": USAGE})
	var action := parts[0]
	var count := 0
	match action:
		"setLevel":
			count = 3
		"destroy":
			count = 2
		"list":
			count = 1
		_:
			return Protocol.failure(id, "invalid_arguments", USAGE)
	if parts.size() != count and parts.size() != count + 1:
		return Protocol.failure(id, "invalid_arguments", USAGE)
	var city_id: String = parts[count] if parts.size() > count else player.world_id
	var world := _worlds.world(city_id)
	if world == null or not world.definition.features.get("city", false):
		return _failure(id, "unknown_city")
	if not _worlds.is_unlocked(city_id):
		return _failure(id, "city_locked")
	if not _definitions.has(city_id):
		var loaded := Definition.for_world(_root, world.definition.generation)
		if loaded.has("error"):
			return Protocol.failure(id, "invalid_city_content", str(loaded["error"]))
		_definitions[city_id] = loaded["data"]
	var definition: Dictionary = _definitions[city_id]
	var state := State.initial() if world.city_state.is_empty() else world.city_state
	if not State.compatible(state, definition):
		return _failure(id, "invalid_city_content")
	if action == "list":
		var lines := PackedStringArray()
		for building in definition["buildings"]:
			lines.append("%s: %d" % [building, State.level(state, building)])
		return Protocol.response(id, {"text": city_id + " — " + ", ".join(lines)})
	var building_id := parts[1]
	if not definition["buildings"].has(building_id):
		return _failure(id, "unknown_building")
	var candidate: Dictionary
	if _planning.has(city_id):
		return _failure(id, "city_update_pending")
	if action == "destroy":
		candidate = State.destroy(state, definition, building_id)
	else:
		if not parts[2].is_valid_int() or parts[2].length() > 3:
			return _failure(id, "invalid_level")
		var target := int(parts[2])
		if target < 1 or target > definition["buildings"][building_id].size():
			return _failure(id, "invalid_level")
		if _planning.size() >= MAX_PLANNING_TASKS:
			return _failure(id, "city_update_pending")
		_planning[city_id] = true
		var snapshot := {"config": world.definition.generation.duplicate(true), "seed": world.definition.seed,
			"previous": world.previous_id, "following": world.following_id, "events": world.completed.duplicate(), "open": world.exit_open}
		var output: Array[Dictionary] = [{}]
		var task := WorkerThreadPool.add_task(func() -> void:
			output[0] = _set_level(snapshot, state, definition, building_id, target))
		var tree := Engine.get_main_loop() as SceneTree
		while not WorkerThreadPool.is_task_completed(task):
			await tree.process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		_planning.erase(city_id)
		var current_state: Dictionary = State.initial() if world.city_state.is_empty() else world.city_state
		if _worlds.player(account_id) != player or current_state != state or world.completed != snapshot["events"] or world.exit_open != snapshot["open"]:
			return _failure(id, "stale_construction")
		candidate = output[0]
	if candidate.has("error"):
		return _failure(id, str(candidate["error"]))
	var result := await _worlds.save_city(city_id, candidate["state"])
	if result == ERR_BUSY:
		return _failure(id, "city_update_pending")
	if result != OK:
		return _failure(id, "storage_unavailable")
	var final_level := State.level(candidate["state"], building_id)
	print("CITY_ADMIN %s %s %s %d" % [account_id, city_id, building_id, final_level])
	return Protocol.response(id, {"text": "%s: %s is now level %d." % [city_id, building_id, final_level]})


func _set_level(snapshot: Dictionary, state: Dictionary, definition: Dictionary, id: String, target: int) -> Dictionary:
	var catalog := Chunk.catalog(_root)
	if catalog.has("error"):
		return {"error": "invalid_terrain"}
	var terrain := Terrain.new()
	var error := terrain.configure(_root, snapshot["config"], snapshot["seed"], catalog)
	if not error.is_empty():
		return {"error": "invalid_terrain"}
	var content := Definition.for_world(_root, snapshot["config"])
	if content.has("error"):
		return {"error": "invalid_city_content"}
	var anchor: Dictionary = {}
	if not snapshot["previous"].is_empty() or not snapshot["following"].is_empty():
		anchor = Overlay.new().initial_portal_anchor(terrain, content)
		if anchor.has("error"):
			return {"error": "invalid_terrain"}
	error = terrain.assemble(_root, snapshot["config"], snapshot["previous"], snapshot["following"], true, true, anchor)
	if not error.is_empty():
		return {"error": "invalid_terrain"}
	var bounds := Rect2i(0, 0, terrain.dimensions.x, terrain.dimensions.z)
	var spawn := terrain.spawn()
	var hall := Layout.hall_site(bounds, Vector2i(floori(spawn.x), floori(spawn.z)))
	if State.level(state, Definition.HALL) > 0:
		hall = State.rectangle(state["buildings"][Definition.HALL], Layout.HALL_SIZE)
	var sample := terrain.column_sampler()
	var elevation := clampi(int(sample.call(hall.get_center().x, hall.get_center().y)["height"]), 4, terrain.dimensions.y - 1)
	var previous := Overlay.new()
	previous.compose(terrain, content, state, true, true)
	Roads.new().build(terrain, previous, snapshot["events"], snapshot["open"])
	var cost := Layout.parcel_cost(terrain, elevation, previous.road_footprint())
	var candidate := State.set_level(state, definition, hall, bounds, id, target, cost, Streets.TERRACED_GAP if terrain.floating else 4)
	if candidate.has("state"):
		candidate["state"]["road_history"] = previous.growth_history()
	return candidate


func _failure(id: String, code: String) -> Dictionary:
	return Protocol.failure(id, code, code.replace("_", " ").capitalize() + ".")
