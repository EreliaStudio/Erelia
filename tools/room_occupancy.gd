extends SceneTree

const Room = preload("res://shared/voxel/dungeon_room.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const ROOT := "res://content"


func _initialize() -> void:
	for name in DirAccess.get_files_at(ROOT + "/rooms"):
		if not name.ends_with(".json"):
			continue
		var path := ROOT + "/rooms/" + name
		var group: Dictionary = JsonFile.read(path).get("data", {})
		if group.get("version") == 2:
			continue
		group.erase("occupied_cells")
		var asset: Dictionary = Prefab.load_file(ROOT, group.get("unit", "")).get("data", {})
		var room := Room.read(asset, group)
		if room.has("error"):
			push_error(path + " " + room.error)
			quit(1)
			return
		group.occupied_cells = room.occupied.map(Prefab.components)
		var error := JsonFile.write(path, group)
		if not error.is_empty():
			push_error(error)
			quit(1)
			return
	quit()
