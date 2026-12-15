extends RefCounted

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


func dungeon(reference: String, seed: String) -> Dictionary:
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
	var random := RandomNumberGenerator.new()
	random.seed = seed.hash()
	var rooms: Array[Dictionary] = []
	for index in range(count):
		var pool: Array = data["rooms"]
		var reference_id: Variant = data.get("end") if index == count - 1 else pool[random.randi_range(0, pool.size() - 1)]
		if not JsonFile.valid_reference(reference_id, "prefabs"):
			return {"error": "Invalid room reference."}
		var room := asset(reference_id)
		var markers: Dictionary = room.get("markers", {})
		if room.is_empty() or Prefab.coordinate(room["size"]) != Vector3i(7, 7, 7) or Prefab.coordinate(room["anchor"]) != Vector3i(3, 1, 3):
			return {"error": "Incompatible room dimensions."}
		if not markers.has("west") or Prefab.coordinate(markers["west"]) != Vector3i(0, 1, 3) or (index < count - 1 and (not markers.has("east") or Prefab.coordinate(markers["east"]) != Vector3i(6, 1, 3))):
			return {"error": "Incompatible room sockets."}
		rooms.append(room)
	return {"rooms": rooms}
