extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Config = preload("res://shared/runtime_config.gd")
const Offline = preload("res://shared/offline_session.gd")
const START_TIMEOUT_MS := 20000
const STOP_TIMEOUT_MS := 15000

var _root: String
var _pid := -1
var _control := ""
var _nonce := ""
var _heartbeat_at := 0
var _endpoint := ""
var _offline_secret := ""


func _init(root: String = "user://local-worlds") -> void:
	_root = ProjectSettings.globalize_path(root)


func _owner_path(owner: String) -> String:
	return _root.path_join(owner.sha256_text())


func _valid_id(id: String) -> bool:
	var pattern := RegEx.new()
	pattern.compile("^[0-9a-f]{32}$")
	return pattern.search(id) != null


func create(owner: String, label: String) -> Dictionary:
	if owner.is_empty() or not JsonFile.valid_name(label):
		return {"error": "Enter a valid world name (64 bytes maximum)."}
	var id := Crypto.new().generate_random_bytes(16).hex_encode()
	var path := _owner_path(owner).path_join(id)
	if DirAccess.make_dir_recursive_absolute(path) != OK:
		return {"error": "Cannot create save directory."}
	var data := {"id": id, "name": label.strip_edges(), "owner": owner}
	var error := JsonFile.write(path.path_join("world.json"), data)
	if not error.is_empty():
		DirAccess.remove_absolute(path)
		return {"error": error}
	return data


func saves(owner: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if owner.is_empty() or not DirAccess.dir_exists_absolute(_root):
		return result
	# All local worlds are available offline. Connected accounts can also
	# continue offline-created worlds, without exposing other accounts' worlds.
	var folders := PackedStringArray()
	if owner == Offline.OWNER:
		for directory in DirAccess.get_directories_at(_root):
			folders.append(_root.path_join(directory))
	else:
		folders.append(_owner_path(owner))
		folders.append(_owner_path(Offline.OWNER))
	for folder in folders:
		if not DirAccess.dir_exists_absolute(folder):
			continue
		for id in DirAccess.get_directories_at(folder):
			if not _valid_id(id):
				continue
			var loaded := JsonFile.read(folder.path_join(id).path_join("world.json"), 4096)
			var data: Variant = loaded.get("data")
			if not data is Dictionary or data.get("id") != id or not data.get("owner") is String or not JsonFile.valid_name(data.get("name")):
				continue
			if _owner_path(data["owner"]) != folder:
				continue
			if owner == Offline.OWNER or data["owner"] in [owner, Offline.OWNER]:
				result.append(data)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]) < str(b["name"]))
	return result


func _save_data(owner: String, id: String) -> Dictionary:
	if not _valid_id(id):
		return {}
	var matches: Array[Dictionary] = []
	for data in saves(owner):
		if data["id"] == id:
			matches.append(data)
	return matches[0] if matches.size() == 1 else {}


func active() -> bool:
	return _pid > 0


func running() -> bool:
	return active() and OS.is_process_running(_pid)


func endpoint() -> String:
	return _endpoint


func _heartbeat(force: bool = false) -> bool:
	var now := Time.get_ticks_msec()
	if not force and now - _heartbeat_at < 1000:
		return true
	var file := FileAccess.open(_control.path_join("heartbeat"), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(str(now))
	file.close()
	_heartbeat_at = now
	return true


func poll() -> void:
	if running():
		_heartbeat()


func offline_secret() -> String:
	return _offline_secret


func start(tree: SceneTree, owner: String, id: String, offline: bool = false) -> Dictionary:
	if offline != (owner == Offline.OWNER):
		return {"error": "Invalid local identity mode."}
	if active():
		return {"error": "A local server is already active."}
	var save := _save_data(owner, id)
	if save.is_empty():
		return {"error": "Unknown local save."}
	var save_owner: String = save["owner"]
	var path := _owner_path(save_owner).path_join(id)
	_control = path.path_join("run")
	# The directory is a per-save exclusive launch guard. Fail closed if a
	# previous abnormal exit left a guard without a confirmed shutdown marker.
	if DirAccess.dir_exists_absolute(_control):
		if not FileAccess.file_exists(_control.path_join("stopped.json")):
			_control = ""
			return {"error": "This save is already running or needs recovery."}
		_remove_control(_control)
	if DirAccess.make_dir_absolute(_control) != OK:
		_control = ""
		return {"error": "Cannot acquire the save launch guard."}
	_nonce = Crypto.new().generate_random_bytes(16).hex_encode()
	var error := JsonFile.write(_control.path_join("launch.json"), {"nonce": _nonce})
	if not error.is_empty() or not _heartbeat(true):
		_remove_control(_control)
		_control = ""
		return {"error": "Cannot write local server control files."}
	if offline:
		_offline_secret = Crypto.new().generate_random_bytes(32).hex_encode()
		var key := FileAccess.open(_control.path_join("offline.key"), FileAccess.WRITE)
		if key == null:
			_cleanup()
			return {"error": "Cannot create local launch capability."}
		key.store_string(_offline_secret)
		key.close()
	# Offline servers have no usable account authority, even when one is running.
	var config := {"account_url": "http://127.0.0.1:1" if offline else Config.account_url(),
		"development": true if offline else Config.development(), "port": 8765, "bind": "127.0.0.1"}
	error = JsonFile.write(_control.path_join("config.json"), config)
	if not error.is_empty():
		_cleanup()
		return {"error": error}
	var executable := OS.get_executable_path()
	var args := PackedStringArray(["--headless"])
	if OS.has_feature("editor"):
		args.append_array(PackedStringArray(["--path", ProjectSettings.globalize_path("res://")]))
	else:
		var server_binary := "EreliaServer.exe" if OS.get_name() == "Windows" else "EreliaServer"
		executable = executable.get_base_dir().path_join("server").path_join(server_binary)
	args.append_array(PackedStringArray(["--", "--server", "--port=0", "--bind=127.0.0.1",
		"--config=" + _control.path_join("config.json"), "--local-id=" + id,
		"--local-state=" + path.path_join("world-state.sqlite3"), "--local-owner=" + save_owner,
		"--local-control=" + _control]))
	if offline:
		args.append("--offline-local")
	else:
		args.append("--local-auth-owner=" + owner)
	_pid = OS.create_process(executable, args)
	if _pid <= 0:
		_cleanup()
		return {"error": "Cannot launch EreliaServer."}
	var deadline := Time.get_ticks_msec() + START_TIMEOUT_MS
	while running() and Time.get_ticks_msec() < deadline:
		poll()
		if FileAccess.file_exists(_control.path_join("ready.json")):
			var loaded := JsonFile.read(_control.path_join("ready.json"), 4096)
			var ready: Variant = loaded.get("data")
			if ready is Dictionary and ready.get("pid") == _pid:
				var port: int = int(ready.get("port", 0))
				if port > 0 and port <= 65535:
					_endpoint = "ws://127.0.0.1:" + str(port)
					return {"endpoint": _endpoint}
		await tree.process_frame
	await stop(tree)
	return {"error": "Local server failed to start."}


func request_stop() -> void:
	if active() and not _control.is_empty():
		var file := FileAccess.open(_control.path_join("stop"), FileAccess.WRITE)
		if file != null:
			file.store_string(_nonce)
			file.close()


func stop(tree: SceneTree) -> bool:
	if not active():
		return true
	request_stop()
	var deadline := Time.get_ticks_msec() + STOP_TIMEOUT_MS
	while running() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	var clean := FileAccess.file_exists(_control.path_join("stopped.json"))
	if running():
		OS.kill(_pid)
		deadline = Time.get_ticks_msec() + 3000
		while running() and Time.get_ticks_msec() < deadline:
			await tree.process_frame
		if running():
			return false
	_cleanup()
	return clean


func _cleanup() -> void:
	if not _control.is_empty():
		var launch := JsonFile.read(_control.path_join("launch.json"), 4096)
		var data: Variant = launch.get("data")
		if data is Dictionary and data.get("nonce") == _nonce:
			_remove_control(_control)
	_control = ""
	_nonce = ""
	_pid = -1
	_endpoint = ""
	_offline_secret = ""


func _remove_control(path: String) -> void:
	for filename in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(filename))
	DirAccess.remove_absolute(path)
