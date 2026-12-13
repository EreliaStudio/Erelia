extends RefCounted


static func installed() -> String:
	if OS.has_feature("editor"):
		return "res://content"
	return OS.get_executable_path().get_base_dir().path_join("content")
