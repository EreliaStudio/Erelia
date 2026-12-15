extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")

var assets: Dictionary = {}
var placements: Array[Dictionary] = []
var _root: String


func _init(root: String) -> void:
	_root = root


func asset(reference: String) -> Dictionary:
	if not assets.has(reference):
		var result := Prefab.load_file(_root, reference)
		if result.has("error"):
			return {}
		assets[reference] = result["data"]
	return assets[reference]


# Four modules surround the open central aisles. A watch post is mandatory,
# adjacent modules must differ and every camp needs shelter and provisions.
func camp(origin: Vector3i, seed: String) -> String:
	var random := RandomNumberGenerator.new()
	random.seed = seed.hash()
	var choices := ["tent", "watch", "cache"]
	var order := [0, 1, 2]
	for i in range(2, 0, -1):
		var j := random.randi_range(0, i)
		var temp: int = order[i]
		order[i] = order[j]
		order[j] = temp
	var repeated: int = order[0] if order[0] != 1 else order[1]
	var layout := [repeated, order[2], order[1] if repeated == order[0] else order[0], repeated]
	if random.randi_range(0, 1):
		layout.reverse()
	for i in range(4):
		var module := asset("prefabs/camp-%s.json" % choices[layout[i]])
		if module.is_empty():
			return "Missing camp module."
		var offset := Vector3i((i % 2) * 4 - 2, 0, (i / 2) * 4 - 2)
		placements.append({"origin": origin + offset, "prefab": module})
	return ""


func dungeon(reference: String) -> Dictionary:
	var source := JsonFile.read(_root.path_join(reference))
	if source.has("error") or not source.get("data") is Dictionary:
		return {"error": "Invalid dungeon definition."}
	var data: Dictionary = source["data"]
	var amount: Variant = data.get("room_count")
	if not (amount is int or amount is float) or int(amount) != amount:
		return {"error": "Expected an integer room count."}
	var count := int(amount)
	if count < 1 or count > 64 or not data.get("rooms") is Array or data["rooms"].is_empty():
		return {"error": "Invalid dungeon room count or pool."}
	var sequence: Variant = data.get("sequence", [])
	if not sequence is Array or sequence.size() >= count:
		return {"error": "Invalid required room sequence."}
	if not Prefab._integer(data.get("floors", 1), 1, count):
		return {"error": "Invalid dungeon floor count."}
	var kit := {"count": count, "floors": int(data.get("floors", 1)), "sequence": [], "pool": []}
	for option in ["floor_drop", "drop_to_end"]:
		if not data.get(option, false) is bool or (data.get(option, false) and kit.floors < 2):
			return {"error": "Invalid dungeon drop option."}
		kit[option] = data.get(option, false)
	if kit.drop_to_end and (kit.floor_drop or count <= kit.floors):
		return {"error": "A drop-only end needs an extra room and a single drop mode."}
	var loaded: Dictionary = {}
	for key in ["rooms", "sequence", "end"]:
		var references: Array = [data.get("end")] if key == "end" else data.get(key, [])
		for path in references:
			if not loaded.has(path):
				if JsonFile.valid_reference(path, "rooms"):
					var group: Variant = JsonFile.read(_root.path_join(path)).get("data")
					if not group is Dictionary or group.get("id") != path.get_file().get_basename() or not JsonFile.valid_reference(group.get("unit"), "prefabs"):
						return {"error": "Invalid room definition."}
					loaded[path] = Room.read(asset(group.unit), group)
				elif JsonFile.valid_reference(path, "prefabs"):
					loaded[path] = Room.read(asset(path))
				else:
					return {"error": "Invalid room reference."}
				if loaded[path].has("error"):
					return loaded[path]
			if key == "end":
				kit.end = loaded[path]
			else:
				kit["pool" if key == "rooms" else key].append(loaded[path])
	return kit
