extends SceneTree

const JsonFile = preload("res://shared/content_json.gd")
const Biome = preload("res://shared/voxel/biome.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Definition = preload("res://shared/voxel/definition.gd")


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var root_path: String = args[0]
	var role: String = args[1]
	for file in DirAccess.get_files_at(root_path.path_join("voxels")):
		if not file.ends_with(".json"):
			continue
		var loaded := JsonFile.read(root_path.path_join("voxels").path_join(file))
		if loaded.has("error") or Definition.resolve_geometry(root_path, loaded["data"]).has("error"):
			_fail("Geometry resolution failed: " + file)
			return
		if role == "client" and Definition.resolve(root_path, loaded["data"]).has("error"):
			_fail("Client texture resolution failed: " + file)
			return
	if role == "server" and DirAccess.dir_exists_absolute(root_path.path_join("textures")):
		_fail("Unexpected server texture directory.")
		return
	if role == "server":
		for file in DirAccess.get_files_at(root_path.path_join("prefabs")):
			if file.ends_with(".json") and Prefab.load_file(root_path, "prefabs/" + file).has("error"):
				_fail("Server prefab resolution failed: " + file)
				return
	if role == "server":
		for file in DirAccess.get_files_at(root_path.path_join("biomes")):
			if file.ends_with(".json") and Biome.load_file(root_path, "biomes/" + file).has("error"):
				_fail("Server biome resolution failed: " + file)
				return
	print("INSTALLED_CONTENT_PASSED")
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
