extends RefCounted

const Catalog = preload("res://shared/world_catalog.gd")

var worlds: Array = []
var path := ""
var dirty := false


func open_file(source: String) -> String:
	var result := Catalog.load_file(source)
	if result.has("error"):
		return result["error"]
	worlds = result["worlds"]
	path = source
	dirty = false
	return ""


func save_file(destination: String) -> String:
	var error := Catalog.save_file(destination, worlds)
	if error.is_empty():
		path = destination
		dirty = false
	return error


func add(id: String, label: String) -> String:
	var candidate := worlds.duplicate(true)
	candidate.append({"id": id, "name": label})
	return _apply(candidate)


func rename(index: int, label: String) -> String:
	if index < 0 or index >= worlds.size():
		return "Select a World."
	var candidate := worlds.duplicate(true)
	candidate[index]["name"] = label
	return _apply(candidate)


func remove(index: int) -> String:
	if index < 0 or index >= worlds.size():
		return "Select a World."
	var candidate := worlds.duplicate(true)
	candidate.remove_at(index)
	return _apply(candidate)


func move(index: int, offset: int) -> String:
	if index < 0 or index >= worlds.size() or index + offset < 0 or index + offset >= worlds.size():
		return "Cannot move this World."
	var candidate := worlds.duplicate(true)
	var item: Dictionary = candidate.pop_at(index)
	candidate.insert(index + offset, item)
	return _apply(candidate)


func _apply(candidate: Array) -> String:
	var error := Catalog.validate(candidate)
	if error.is_empty() and candidate != worlds:
		worlds = candidate
		dirty = true
	return error
