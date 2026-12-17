extends RefCounted

const References = preload("res://applications/content_studio/asset_references.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")
const Voxel = preload("res://shared/voxel/definition.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Biome = preload("res://shared/voxel/biome.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const Camp = preload("res://shared/voxel/camp_definition.gd")
const City = preload("res://applications/server/world/city_definition.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const World = preload("res://shared/world_config.gd")
const Server = preload("res://shared/server_config.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

# Revalidate explicitly dependent authoring assets against an isolated candidate.
# The live workspace is never modified, even on a failed dependency check.
static func check(root: String, reference: String, candidate: Dictionary) -> String:
	if not FileAccess.file_exists(root.path_join(reference)):
		return ""
	var old := JsonFile.read(root.path_join(reference), 0)
	if old.has("error"):
		return old.error
	if _equal_json(old.data, candidate):
		return ""
	var documents: Dictionary = {}
	for folder in References.FOLDERS:
		for filename in DirAccess.get_files_at(root.path_join(folder)):
			if not filename.ends_with(".json"):
				continue
			var path: String = folder + "/" + filename
			var loaded := JsonFile.read(root.path_join(path), 0)
			if loaded.has("error"):
				return "Cannot verify dependencies in " + path
			documents[path] = loaded.data
	var affected: Array[String] = [reference]
	var cursor := 0
	while cursor < affected.size():
		var changed: String = affected[cursor]
		cursor += 1
		for path: String in documents:
			if not path in affected and _depends_on(path, documents[path], changed):
				affected.append(path)
	if affected.size() == 1:
		return ""
	var sandbox := "user://studio-validation-" + Crypto.new().generate_random_bytes(12).hex_encode()
	var error := _snapshot(root, sandbox, documents, reference, candidate)
	if error.is_empty():
		for path in affected:
			if path == reference:
				continue
			error = _validate(sandbox, path, documents[path])
			if not error.is_empty():
				error = "Change would invalidate " + path + ": " + error
				break
	_remove(sandbox)
	return error


static func _depends_on(path: String, data: Variant, changed: String) -> bool:
	if References._contains(data, changed, ""):
		return true
	if not data is Dictionary or not path.begins_with("worlds/"):
		return false
	# Any world may host a city under the server cadence. Camps similarly
	# use a default kit when enabled without an explicit asset reference.
	return changed == data.get("city_definition", City.DEFAULT_REFERENCE) or ((data.get("camps", 0) is float or data.get("camps", 0) is int) and data.get("camps", 0) > 0 and changed == data.get("camp_definition", Camp.DEFAULT))


# Same validation for direct World saves and upstream asset transactions.
static func world_error(root: String, data: Dictionary) -> String:
	var error := World.validate(data)
	if not error.is_empty():
		return error
	for reference in data.biomes:
		var biome := Biome.load_file(root, reference)
		if biome.has("error"):
			return str(biome.error)
	for references in data.prefabs.values():
		for reference in references:
			var prefab := Prefab.load_file(root, reference)
			if prefab.has("error"):
				return str(prefab.error)
	var dungeons: Array = data.minor_dungeons.duplicate()
	if not data.grand_dungeon.is_empty():
		dungeons.append(data.grand_dungeon)
	for reference in dungeons:
		var loaded := JsonFile.read(root.path_join(reference))
		if loaded.has("error") or not loaded.get("data") is Dictionary:
			return "Invalid dungeon reference: " + reference
		var definition := Composer.new(root).dungeon_definition(loaded.data)
		if definition.has("error"):
			return str(definition.error)
	if data.has("camp_definition") or int(data.get("camps", 0)) > 0:
		var camp := Camp.load_file(root, data.get("camp_definition", Camp.DEFAULT))
		if camp.has("error"):
			return str(camp.error)
	# Legacy worlds with no authored override retain the runtime default.
	if data.has("city_prefabs") or data.has("city_definition"):
		var city := City.for_world(root, data)
		if city.has("error"):
			return str(city.error)
	var catalog := Chunk.catalog(root)
	if catalog.has("error"):
		return str(catalog.error)
	return Terrain.new().configure(root, data, data.seed, catalog)


static func _snapshot(root: String, sandbox: String, documents: Dictionary, reference: String, candidate: Dictionary) -> String:
	for folder in References.FOLDERS:
		if DirAccess.make_dir_recursive_absolute(sandbox.path_join(folder)) != OK:
			return "Cannot stage dependency validation."
	for path: String in documents:
		var error := JsonFile.write(sandbox.path_join(path), candidate if path == reference else documents[path], "  ", 0)
		if not error.is_empty():
			return error
	# Texture and voxel resolution use authored atlas files. Copy only the
	# approved image directory; models and other binaries are not read here.
	var images := sandbox.path_join("textures/images")
	if DirAccess.make_dir_recursive_absolute(images) != OK:
		return "Cannot stage texture validation."
	for filename in DirAccess.get_files_at(root.path_join("textures/images")):
		if filename.get_extension().to_lower() == "png" and DirAccess.copy_absolute(root.path_join("textures/images").path_join(filename), images.path_join(filename)) != OK:
			return "Cannot stage texture " + filename
	return ""


static func _validate(root: String, reference: String, data: Variant) -> String:
	if not data is Dictionary:
		return "Invalid dependent document."
	match reference.get_slice("/", 0):
		"shapes":
			var error := Shape.validate(data)
			return error if not error.is_empty() else Shape.collision(root, data).get("error", "")
		"textures":
			return TextureAsset.validate(root, data)
		"voxels":
			return Voxel.resolve(root, data).get("error", "")
		"prefabs":
			return Prefab.validate(root, data)
		"biomes":
			return Biome.validate(root, data)
		"rooms":
			return Room.load_definition(root, data).get("error", "")
		"octotiles":
			return Octotile.validate_definition(root, data).get("error", "")
		"dungeons":
			return Composer.new(root).dungeon_definition(data).get("error", "")
		"camps":
			var kit := Camp.validate(root, data)
			return kit.error if kit.has("error") else Camp.compose(kit, Vector3i.ZERO, "studio-validation").get("error", "")
		"cities":
			return City.validate(root, data).get("error", "")
		"worlds":
			return world_error(root, data)
		"servers":
			var error := Server.validate(data)
			if not error.is_empty():
				return error
			for city_reference in data.get("city_definitions", {}).values():
				var city := City.load_file(root, {}, city_reference)
				if city.has("error"):
					return str(city.error)
	return ""


static func _remove(path: String) -> void:
	for filename in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(filename))
	for folder in DirAccess.get_directories_at(path):
		_remove(path.path_join(folder))
	DirAccess.remove_absolute(path)

# JSON parsing returns floats even when source fields are authored as integers.
# Treat numerically identical values as unchanged without expensive staging.
static func _equal_json(a: Variant, b: Variant) -> bool:
	if (a is float or a is int) and (b is float or b is int):
		return float(a) == float(b)
	if typeof(a) != typeof(b):
		return false
	if a is Dictionary:
		if a.size() != b.size():
			return false
		for key in a:
			if not b.has(key) or not _equal_json(a[key], b[key]):
				return false
		return true
	if a is Array:
		if a.size() != b.size():
			return false
		for i in range(a.size()):
			if not _equal_json(a[i], b[i]):
				return false
		return true
	return a == b
