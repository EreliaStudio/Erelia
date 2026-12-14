extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Accounts = preload("res://shared/account_api.gd")

var _root: String


func _init(root: String = "user://private-servers") -> void:
	_root = ProjectSettings.globalize_path(root)


func _path(owner: String) -> String:
	return _root.path_join(owner.sha256_text() + ".json")


func read(owner: String, official: String) -> Array[String]:
	var result: Array[String] = []
	if owner.is_empty() or not FileAccess.file_exists(_path(owner)):
		return result
	var data: Variant = JsonFile.read(_path(owner), 65536).get("data")
	if not data is Array:
		return result
	for value in data:
		if value is String and value != official and Accounts.secure_game_endpoint(value) and not result.has(value):
			result.append(value)
			if result.size() == 100:
				break
	return result


func write(owner: String, endpoints: Array[String], official: String) -> String:
	if owner.is_empty():
		return "Missing account."
	var clean: Array[String] = []
	for endpoint in endpoints:
		if endpoint != official and Accounts.secure_game_endpoint(endpoint) and not clean.has(endpoint):
			clean.append(endpoint)
			if clean.size() == 100:
				break
	if DirAccess.make_dir_recursive_absolute(_root) != OK:
		return "Cannot create server history directory."
	return JsonFile.write(_path(owner), clean)
