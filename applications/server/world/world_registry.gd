extends RefCounted

const Definition = preload("res://applications/server/world/world_definition.gd")
const World = preload("res://applications/server/world/world.gd")
const Player = preload("res://applications/server/world/player.gd")
const Catalog = preload("res://shared/world_catalog.gd")
const ServerConfig = preload("res://shared/server_config.gd")
const JsonFile = preload("res://shared/content_json.gd")
const WorldConfig = preload("res://shared/world_config.gd")
const State = preload("res://applications/server/world/server_state.gd")

var _worlds: Dictionary[String, World] = {}
var _order: Array[String] = []
var _players: Dictionary[String, Player] = {}
var _state := State.new()
var _pending: Dictionary[String, bool] = {}
var _unlock_pending := false
var _city_pending: Dictionary = {}


func initialize(config_path: String, state_path: String, server_id: String, seed: String) -> Error:
	var source := JsonFile.read(config_path)
	if source.has("error"):
		return ERR_INVALID_DATA
	var existing := _state.existing_plan(state_path)
	if existing.has("error"):
		push_error(existing["error"])
		return ERR_INVALID_DATA
	var loaded := Catalog.load_file(config_path) if source["data"] is Array else ServerConfig.compose(config_path, seed, existing)
	seed = loaded.get("seed", seed)
	if loaded.has("error") or seed.is_empty():
		push_error(str(loaded.get("error", "Missing server seed.")))
		return ERR_INVALID_DATA
	var fingerprints: Dictionary = {}
	for item in loaded["worlds"]:
		var id: String = item["id"]
		var label: String = item["name"]
		_order.append(id)
		var config: Dictionary = item.get("definition", WorldConfig.create(id, label))
		var flags: Dictionary = item.get("features", ServerConfig.flags(false, config))
		var definition := Definition.new(id, label, seed, config, flags)
		_worlds[id] = World.new(definition)
		fingerprints[id] = definition.fingerprint()
	for index in range(_order.size()):
		var entry: World = _worlds[_order[index]]
		entry.previous_id = _order[index - 1] if index > 0 else ""
		entry.following_id = _order[index + 1] if index + 1 < _order.size() else ""
	var error := _state.initialize(state_path, server_id, seed, _order, fingerprints, loaded.get("plan", {}))
	if error == OK:
		for id in _worlds:
			_worlds[id].city_state = _state.city_state(id)
			_worlds[id].completed = _state.events(id)
			_worlds[id].exit_open = _state.is_unlocked(_worlds[id].following_id)
	return error


func join(account_id: String, label: String) -> Error:
	if _players.has(account_id) or _pending.has(account_id):
		return ERR_ALREADY_EXISTS
	_pending[account_id] = true
	var result := await _state.restore_player(account_id)
	_pending.erase(account_id)
	if result["error"] != OK:
		return result["error"]
	var destination: String = result["world_id"]
	var player := Player.new(account_id, label, destination)
	player.saved_position = result.get("position")
	player.saved_active_mask = int(result.get("active_mask", 7))
	_players[account_id] = player
	_worlds[destination].members[account_id] = player
	return OK


func leave(account_id: String) -> String:
	var player := _players.get(account_id) as Player
	if player == null:
		return ""
	var previous := player.world_id
	_worlds[previous].members.erase(account_id)
	_players.erase(account_id)
	return previous


func player(account_id: String) -> Player:
	return _players.get(account_id) as Player


func world(id: String) -> World:
	return _worlds.get(id) as World


func checkpoint(account_id: String, world_id: String, position: Vector3, active_mask: int = -1) -> void:
	var member := player(account_id)
	if member != null and member.world_id == world_id and not _pending.has(account_id):
		_state.queue_position(account_id, world_id, position, active_mask)


func checkpoint_squad_selection(account_id: String, mask: int) -> void:
	_state.queue_squad_selection(account_id, mask)


func collect_positions() -> void:
	_state.collect_positions()


func flush_positions() -> void:
	_state.flush_positions()


func catalog() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for id in _order:
		result.append({"id": id, "name": _worlds[id].definition.label,
			"unlocked": _state.is_unlocked(id)})
	return result


func presence(world_id: String) -> Array[String]:
	return _worlds[world_id].player_names()


func seed_for(world_id: String) -> String:
	return _worlds[world_id].definition.seed


func complete_site(world_id: String, site: String) -> Error:
	if not _worlds.has(world_id) or not is_unlocked(world_id) or site.is_empty():
		return ERR_INVALID_PARAMETER
	var current := _worlds[world_id]
	if current.completed.has(site):
		return OK
	var error := await _state.record_site(world_id, site)
	if error == OK:
		current.completed[site] = true
	return error


func travel(account_id: String, destination: String, arrival: Vector3, local: bool = false) -> String:
	var member := player(account_id)
	if member == null:
		return "unknown_player"
	if not _worlds.has(destination):
		return "unknown_world"
	if not _state.is_unlocked(destination):
		return "world_locked"
	if absi(_order.find(destination) - _order.find(member.world_id)) != (0 if local else 1):
		return "invalid_transition"
	if _pending.has(account_id):
		return "travel_pending"
	_pending[account_id] = true
	var result := await _state.save_location(account_id, destination, arrival)
	_pending.erase(account_id)
	if result == ERR_INVALID_PARAMETER:
		return "invalid_arrival"
	if result != OK:
		return "storage_unavailable"
	if player(account_id) != member:
		return "disconnected"
	member.saved_position = arrival
	if not local:
		_worlds[member.world_id].members.erase(account_id)
		member.world_id = destination
		_worlds[destination].members[account_id] = member
	return ""


# Called by authoritative dungeon completion only, never by a network handler.
# Empty error and no unlocked ID means a repeated completion or the final World.
func complete_grand_dungeon(world_id: String) -> Dictionary:
	var index := _order.find(world_id)
	if index < 0:
		return {"error": "unknown_world"}
	if not _state.is_unlocked(world_id):
		return {"error": "world_locked"}
	if not _worlds[world_id].definition.features.get("grand_dungeon", true):
		return {"error": "grand_dungeon_disabled"}
	if index + 1 == _order.size() or _state.is_unlocked(_order[index + 1]):
		# The final floor and older saves with an open portal need only
		# the idempotent site event.
		if await complete_site(world_id, "grand") != OK:
			return {"error": "storage_unavailable"}
		return {}
	var next := _order[index + 1]
	if _unlock_pending:
		return {"error": "unlock_pending"}
	_unlock_pending = true
	var result := await _state.unlock_after_grand_dungeon(world_id, next)
	_unlock_pending = false
	if result != OK:
		return {"error": "storage_unavailable"}
	_worlds[world_id].completed["grand"] = true
	_worlds[world_id].exit_open = true
	return {"unlocked": next}


func is_unlocked(world_id: String) -> bool:
	return _state.is_unlocked(world_id)


func save_city(world_id: String, candidate: Dictionary) -> Error:
	if _city_pending.has(world_id):
		return ERR_BUSY
	_city_pending[world_id] = true
	var error := await _state.save_city(world_id, candidate)
	_city_pending.erase(world_id)
	if error == OK:
		_worlds[world_id].city_state = _state.city_state(world_id)
	return error
