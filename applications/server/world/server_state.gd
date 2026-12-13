extends RefCounted

var _path: String
var _data: Dictionary


func initialize(path: String, server_id: String, seed: String, world_ids: Array[String]) -> Error:
	_path = path
	if FileAccess.file_exists(_path):
		var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(_path))
		if not value is Dictionary:
			return ERR_FILE_CORRUPT
		if value.get("version") != 1 or value.get("server_id") != server_id or value.get("seed") != seed:
			return ERR_INVALID_DATA
		var unlocked: Variant = value.get("unlocked")
		var players: Variant = value.get("players")
		if not unlocked is Array or unlocked.is_empty() or unlocked.size() > world_ids.size() or not players is Dictionary:
			return ERR_INVALID_DATA
		for i in range(unlocked.size()):
			if unlocked[i] != world_ids[i]:
				return ERR_INVALID_DATA
		for account in players:
			if not account is String or not players[account] is String or not players[account] in unlocked:
				return ERR_INVALID_DATA
		_data = value
		return OK
	return _commit({"version": 1, "server_id": server_id, "seed": seed,
		"unlocked": [world_ids[0]], "players": {}})


func is_unlocked(world_id: String) -> bool:
	return world_id in _data["unlocked"]


func last_world(account_id: String) -> String:
	return _data["players"].get(account_id, _data["unlocked"][0])


func save_location(account_id: String, world_id: String) -> Error:
	if _data["players"].get(account_id) == world_id:
		return OK
	var next := _data.duplicate(true)
	next["players"][account_id] = world_id
	return _commit(next)


func unlock(world_id: String) -> Error:
	if is_unlocked(world_id):
		return OK
	var next := _data.duplicate(true)
	next["unlocked"].append(world_id)
	return _commit(next)


func _commit(next: Dictionary) -> Error:
	var absolute := ProjectSettings.globalize_path(_path)
	var directory := absolute.get_base_dir()
	var error := DirAccess.make_dir_recursive_absolute(directory)
	if error != OK and error != ERR_ALREADY_EXISTS:
		return error
	var temporary := absolute + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(next, "\t") + "\n")
	file.flush()
	error = file.get_error()
	file.close()
	if error != OK:
		return error
	error = DirAccess.rename_absolute(temporary, absolute)
	if error == OK:
		_data = next
	return error
