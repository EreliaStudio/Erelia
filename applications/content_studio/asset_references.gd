extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const FOLDERS := ["servers", "worlds", "shapes", "textures", "voxels", "prefabs", "biomes", "cities", "dungeons", "rooms", "camps", "octotiles", "creatures", "behaviors", "entities"]


# Stable built-in assets can also have implicit engine references. Never
# remove them. Custom assets may be removed only when every content document
# is readable and no exact path reference (including a map key) exists.
static func removal_error(root: String, reference: String) -> String:
	if FileAccess.file_exists("res://content/" + reference):
		return "Bundled assets have runtime defaults and cannot be removed or renamed."
	for folder in FOLDERS:
		for filename in DirAccess.get_files_at(root.path_join(folder)):
			if not filename.ends_with(".json"):
				continue
			var path: String = folder + "/" + filename
			if path == reference:
				continue
			var result := JsonFile.read(root.path_join(path), 0)
			if result.has("error"):
				return "Cannot verify references in " + path
			if _contains(result.data, reference, reference.get_file().get_basename() if reference.begins_with("creatures/") else ""):
				return "Asset is referenced by " + path
	if reference.begins_with("worlds/") and FileAccess.file_exists(root.path_join("worlds.json")):
		var legacy := JsonFile.read(root.path_join("worlds.json"), 0)
		if legacy.has("error") or _contains(legacy.data, reference, reference.get_file().get_basename()):
			return "World may be referenced by legacy worlds.json."
	return ""


static func _contains(value: Variant, reference: String, model_id: String) -> bool:
	if value is String:
		return value == reference or (not model_id.is_empty() and value == model_id)
	if value is Dictionary:
		for key in value:
			if key == reference or _contains(value[key], reference, model_id):
				return true
	elif value is Array:
		for entry in value:
			if _contains(entry, reference, model_id):
				return true
	return false
