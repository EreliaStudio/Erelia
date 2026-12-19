extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const ContentRoot = preload("res://shared/content_root.gd")

const DEFAULT_ROOT := "user://content-studio/workspaces"
const SOURCE_REFERENCE := "res://content"
const FOLDERS: Array[String] = [
	"servers", "worlds", "shapes", "textures", "textures/images", "voxels",
	"prefabs", "biomes", "cities", "dungeons", "rooms", "camps", "octotiles",
	"creatures", "behaviors", "entities",
]

var root := DEFAULT_ROOT


func configure(root_path: String = DEFAULT_ROOT) -> void:
	root = root_path if not root_path.is_empty() else DEFAULT_ROOT


func list() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var base := _absolute(root)
	if not DirAccess.dir_exists_absolute(base):
		return result
	var directories := DirAccess.get_directories_at(base)
	directories.sort()
	for directory in directories:
		if directory.begins_with(".") or not JsonFile.valid_id(directory):
			continue
		var path := base.path_join(directory)
		if not DirAccess.dir_exists_absolute(path):
			continue
		result.append({"id": directory, "path": path})
	return result


func managed_path(workspace_id: String) -> String:
	if not JsonFile.valid_id(workspace_id):
		return ""
	return _absolute(root).path_join(workspace_id)


func create(workspace_id: String) -> Dictionary:
	if not JsonFile.valid_id(workspace_id):
		return {"error": "Use a lowercase workspace ID of 1 to 24 letters, digits, underscores or hyphens."}
	var base := _absolute(root)
	if DirAccess.make_dir_recursive_absolute(base) not in [OK, ERR_ALREADY_EXISTS]:
		return {"error": "Cannot create the workspace directory."}
	var target := base.path_join(workspace_id)
	if DirAccess.dir_exists_absolute(target):
		return {"error": "Workspace already exists."}
	var staging := base.path_join(".%s.%s.tmp" % [workspace_id, Crypto.new().generate_random_bytes(8).hex_encode()])
	if DirAccess.make_dir_recursive_absolute(staging) != OK:
		return {"error": "Cannot create the workspace staging directory."}
	var error := _copy_source(staging)
	if error.is_empty():
		for folder in FOLDERS:
			if DirAccess.make_dir_recursive_absolute(staging.path_join(folder)) not in [OK, ERR_ALREADY_EXISTS]:
				error = "Cannot create workspace folder " + folder + "."
				break
	if error.is_empty() and DirAccess.dir_exists_absolute(target):
		error = "Workspace already exists."
	if error.is_empty() and DirAccess.rename_absolute(staging, target) != OK:
		error = "Cannot finalize the workspace."
	if not error.is_empty():
		_remove_tree(staging)
		return {"error": error}
	return {"path": target}


func open(path: String) -> String:
	var base := _normalize(_absolute(root))
	var target := _normalize(_absolute(path))
	if target == base or not target.begins_with(base + "/"):
		return "Workspace must be a managed local workspace."
	if not DirAccess.dir_exists_absolute(target):
		return "Workspace does not exist."
	for folder in ["shapes", "voxels", "prefabs"]:
		if not DirAccess.dir_exists_absolute(target.path_join(folder)):
			return "Workspace is incomplete: missing " + folder + "."
	return ""


func _copy_source(destination: String) -> String:
	var source := SOURCE_REFERENCE
	if not DirAccess.dir_exists_absolute(_absolute(source)):
		source = ContentRoot.installed()
	if not DirAccess.dir_exists_absolute(_absolute(source)):
		return "Bundled content is unavailable."
	return _copy_tree(source, destination)


func _copy_tree(source: String, destination: String) -> String:
	if DirAccess.make_dir_recursive_absolute(destination) not in [OK, ERR_ALREADY_EXISTS]:
		return "Cannot create workspace folder."
	for filename in DirAccess.get_files_at(source):
		if filename.ends_with(".import") or filename.ends_with(".uid"):
			continue
		var input := FileAccess.open(source.path_join(filename), FileAccess.READ)
		if input == null:
			return "Cannot read bundled content file."
		var bytes := input.get_buffer(input.get_length())
		input.close()
		var output := FileAccess.open(destination.path_join(filename), FileAccess.WRITE)
		if output == null:
			return "Cannot write workspace content file."
		output.store_buffer(bytes)
		var write_error := output.get_error()
		output.close()
		if write_error != OK:
			return "Cannot write workspace content file."
	for directory in DirAccess.get_directories_at(source):
		if directory.begins_with("."):
			continue
		var error := _copy_tree(source.path_join(directory), destination.path_join(directory))
		if not error.is_empty():
			return error
	return ""


func _absolute(path: String) -> String:
	if path.begins_with("res://") or path.begins_with("user://"):
		return ProjectSettings.globalize_path(path)
	return path


func _normalize(path: String) -> String:
	return path.replace("\\", "/").simplify_path().trim_suffix("/")


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for filename in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(filename))
	for directory in DirAccess.get_directories_at(path):
		_remove_tree(path.path_join(directory))
	DirAccess.remove_absolute(path)
