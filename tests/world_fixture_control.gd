extends RefCounted


static func complete(world_id: String) -> Error:
	var path := OS.get_environment("TEST_WORLD_TRIGGER")
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(world_id)
	file.close()
	return DirAccess.rename_absolute(path + ".tmp", path)
