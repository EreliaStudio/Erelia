extends RefCounted

const Portal = preload("res://shared/voxel/portal_layout.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")

const FORT_SIDE := 32
const CASTLE_SIDE := 64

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
		var size := Prefab.coordinate(module.size)
		if size.x != 4 or size.z != 4 or size.y > 7 or Prefab.coordinate(module.anchor) != Vector3i(2, 1, 2):
			return "Camp module exceeds its reserved slot or has an invalid anchor."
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


# Every exterior gate faces north. Its pad provides a continuous stone floor
# underneath the authored three-wide aisle. The return point is inside it.
static func valid_entrance(building: Dictionary, side: int) -> bool:
	if building.is_empty() or not Portal.validate_prefab(building).is_empty():
		return false
	var size := Prefab.coordinate(building.size)
	var anchor := Prefab.coordinate(building.anchor)
	if size.x != side or size.z != side or anchor != Vector3i(side / 2, 1, side / 2):
		return false
	if Prefab.coordinate(building.markers.arrival) != anchor + Vector3i.FORWARD * 2:
		return false
	if not building.markers.has("entrance") or Prefab.coordinate(building.markers.entrance) != Vector3i(anchor.x, 1, 0):
		return false
	var triggers := 0
	for cell in building.cells:
		var point := Prefab.coordinate(cell.position)
		if cell.voxel == Portal.PORTAL_VOXEL:
			if point.z != anchor.z or absi(point.x - anchor.x) > 1 or point.y < 1 or point.y > 4:
				return false
			triggers += 1
		if point.z >= anchor.z or absi(point.x - anchor.x) > 1:
			continue
		if (point.y == 0 and cell.voxel == Prefab.AIR) or (point.y >= 1 and point.y <= 3 and cell.voxel != Prefab.AIR):
			return false
	return triggers == 12
