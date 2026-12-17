extends RefCounted

const Portal = preload("res://shared/voxel/portal_layout.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")

const Decoration = preload("res://shared/voxel/dungeon_decoration.gd")
const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const Camp = preload("res://shared/voxel/camp_definition.gd")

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


func camp_kit(reference: String) -> Dictionary:
	return Camp.load_file(_root, reference)


func camp(origin: Vector3i, seed: String, kit: Dictionary) -> String:
	var result := Camp.compose(kit, origin, seed)
	if result.has("error"):
		return result.error
	placements.append_array(result.placements)
	return ""


func dungeon(reference: String) -> Dictionary:
	if not JsonFile.valid_reference(reference, "dungeons"):
		return {"error": "Invalid dungeon definition reference."}
	var source := JsonFile.read(_root.path_join(reference))
	if source.has("error") or not source.get("data") is Dictionary:
		return {"error": "Invalid dungeon definition."}
	return dungeon_definition(source.data)


func dungeon_definition(data: Dictionary) -> Dictionary:
	var amount: Variant = data.get("room_count")
	if not Prefab._integer(amount, 1, 64):
		return {"error": "Invalid dungeon room count."}
	var count := int(amount)
	var entrance: Variant = data.get("entrance", [])
	if entrance is String:
		entrance = [entrance]
	var sequence: Variant = data.get("sequence", [])
	var required: Variant = data.get("required", [])
	var filler: Variant = data.get("rooms", [])
	var end: Variant = data.get("end")
	if end is String:
		end = [end]
	if not entrance is Array or not sequence is Array or not required is Array or not filler is Array or not end is Array or end.is_empty():
		return {"error": "Invalid dungeon room pools."}
	var mandatory: int = sequence.size() + required.size() + 1 + int(not entrance.is_empty())
	if mandatory > count or (mandatory < count and filler.is_empty()):
		return {"error": "Room count must accommodate every required slot, the final room and enough filler rooms."}
	if not Prefab._integer(data.get("floors", 1), 1, count):
		return {"error": "Invalid dungeon floor count."}
	var octotiles := Octotile.load_pools(_root, data)
	if octotiles.has("error"):
		return octotiles
	var decorations := Decoration.load_profiles(_root, data.get("decoration", {}))
	if decorations.has("error"):
		return decorations
	if not data.get("junctions", false) is bool:
		return {"error": "Dungeon junctions must be a boolean."}
	var kit := {"junctions": data.get("junctions", false), "decoration": decorations, "octotiles": octotiles, "count": count, "floors": int(data.get("floors", 1)), "sequence": [], "required": [], "pool": [], "end_pool": []}
	var loaded: Dictionary = {}
	var entrances := _load_pool(entrance, loaded)
	if entrances.has("error"):
		return entrances
	kit["entrance"] = entrances.rooms
	for path in sequence:
		var room := _load_room(path, loaded)
		if room.has("error"):
			return room
		kit.sequence.append(room)
	for slot in required:
		# Each entry is one mandatory slot. Repeating a slot requests an
		# additional room, while its variants are alternatives, not quota.
		if not slot is Dictionary or not JsonFile.valid_id(slot.get("id")) or not slot.get("variants") is Array or slot.variants.is_empty():
			return {"error": "Required room slots need an ID and a nonempty variant list."}
		var variants := _load_pool(slot.variants, loaded)
		if variants.has("error"):
			return variants
		kit.required.append({"id": slot.id, "variants": variants.rooms})
	var fillers := _load_pool(filler, loaded)
	if fillers.has("error"):
		return fillers
	var endings := _load_pool(end, loaded)
	if endings.has("error"):
		return endings
	kit.pool = fillers.rooms
	kit.end_pool = endings.rooms
	kit.end = kit.end_pool[0] # Legacy callers still inspect the first end.
	return kit


func _load_pool(references: Array, loaded: Dictionary) -> Dictionary:
	if references.size() > 128:
		return {"error": "Dungeon variant pool exceeds 128 rooms."}
	var result: Array = []
	var seen: Dictionary = {}
	for path in references:
		var room := _load_room(path, loaded)
		if room.has("error"):
			return room
		if seen.has(path):
			return {"error": "Duplicate room variant: " + path}
		seen[path] = true
		result.append(room)
	return {"rooms": result}


func _load_room(path: Variant, loaded: Dictionary) -> Dictionary:
	if not path is String:
		return {"error": "Invalid room reference."}
	if not loaded.has(path):
		if JsonFile.valid_reference(path, "rooms"):
			loaded[path] = Room.load_file(_root, path)
		elif JsonFile.valid_reference(path, "prefabs"):
			loaded[path] = Room.read(asset(path))
		else:
			return {"error": "Invalid room reference."}
	return loaded[path]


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
