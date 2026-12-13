extends RefCounted

static func read(path: String, max_bytes: int = 262144) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"error": "Cannot open " + path}
	if max_bytes > 0 and file.get_length() > max_bytes:
		return {"error": "Configuration exceeds %d bytes." % max_bytes}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		return {"error": "Invalid JSON at line %d." % parser.get_error_line()}
	return {"data": parser.data}


static func write(path: String, data: Variant, indent: String = "  ", max_bytes: int = 262144) -> String:
	var absolute := ProjectSettings.globalize_path(path)
	var temporary := absolute + "." + Crypto.new().generate_random_bytes(8).hex_encode() + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return "Cannot create temporary file."
	var encoded := JSON.stringify(data, indent) + "\n"
	if max_bytes > 0 and encoded.to_utf8_buffer().size() > max_bytes:
		file.close()
		DirAccess.remove_absolute(temporary)
		return "Configuration exceeds %d bytes." % max_bytes
	file.store_string(encoded)
	file.flush()
	var error := file.get_error()
	file.close()
	if error != OK or DirAccess.rename_absolute(temporary, absolute) != OK:
		DirAccess.remove_absolute(temporary)
		return "Cannot replace configuration."
	return ""


static func valid_id(value: Variant) -> bool:
	if not value is String:
		return false
	var pattern := RegEx.new()
	pattern.compile("^[a-z0-9][a-z0-9_-]{0,23}$")
	return pattern.search(value) != null


static func valid_name(value: Variant) -> bool:
	if not value is String or value.strip_edges().is_empty() or value.to_utf8_buffer().size() > 64:
		return false
	for character in value:
		if character.unicode_at(0) < 32 or character.unicode_at(0) == 127:
			return false
	return true


static func valid_reference(value: Variant, folder: String) -> bool:
	return value is String and value.begins_with(folder + "/") and value.ends_with(".json") and valid_id(value.get_file().get_basename()) and value == folder + "/" + value.get_file()
