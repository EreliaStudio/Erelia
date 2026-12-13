extends RefCounted

const MAX_WORLDS := 12
const DEFAULT_PATH := "res://content/worlds.json"


static func validate(data: Variant) -> String:
	if not data is Array or data.is_empty() or data.size() > MAX_WORLDS:
		return "Expected 1 to %d worlds." % MAX_WORLDS
	var pattern := RegEx.new()
	pattern.compile("^[a-z0-9][a-z0-9_-]{0,23}$")
	var ids: Dictionary = {}
	for index in range(data.size()):
		var item: Variant = data[index]
		if not item is Dictionary or item.size() != 2 or not item.get("id") is String or not item.get("name") is String:
			return "World %d: expected id and name." % (index + 1)
		var id: String = item["id"]
		var label: String = item["name"]
		if pattern.search(id) == null:
			return "World %d: invalid ID." % (index + 1)
		if ids.has(id):
			return "Duplicate ID: " + id
		ids[id] = true
		if label.strip_edges().is_empty() or label.to_utf8_buffer().size() > 64:
			return "World %d: name must contain 1–64 UTF-8 bytes." % (index + 1)
		for character in label:
			if character.unicode_at(0) < 32 or character.unicode_at(0) == 127:
				return "World %d: control characters are not allowed." % (index + 1)
	return ""


static func load_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"error": "Cannot open catalog."}
	if file.get_length() > 16384:
		return {"error": "Catalog exceeds 16 KiB."}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK:
		return {"error": "Invalid JSON at line %d." % parser.get_error_line()}
	var error := validate(parser.data)
	if not error.is_empty():
		return {"error": error}
	return {"worlds": parser.data}


static func save_file(path: String, worlds: Array) -> String:
	var error := validate(worlds)
	if not error.is_empty():
		return error
	var absolute := ProjectSettings.globalize_path(path)
	# Keep the original file intact unless the complete replacement succeeds.
	var temporary := absolute + "." + Crypto.new().generate_random_bytes(8).hex_encode() + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return "Cannot create temporary file."
	file.store_string(JSON.stringify(worlds, "  ") + "\n")
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK or DirAccess.rename_absolute(temporary, absolute) != OK:
		DirAccess.remove_absolute(temporary)
		return "Cannot replace catalog."
	return ""
