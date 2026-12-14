extends RefCounted

const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
## Vector3i representation limit; not a gameplay or authoring size budget.
const MAX_DIMENSION := 2147483647
## Explicit terrain removal, distinct from an absent (preserve) cell.
const AIR := "air"


static func coordinate(value: Array) -> Vector3i:
	return Vector3i(int(value[0]), int(value[1]), int(value[2]))


static func components(value: Vector3i) -> Array:
	return [value.x, value.y, value.z]


static func in_bounds(point: Vector3i, size: Vector3i) -> bool:
	return point.x >= 0 and point.y >= 0 and point.z >= 0 and point.x < size.x and point.y < size.y and point.z < size.z


static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= minimum and value <= maximum and value == int(value)


static func _vector(value: Variant, minimum: int, maximum: int) -> bool:
	if not value is Array or value.size() != 3:
		return false
	for component in value:
		if not _integer(component, minimum, maximum):
			return false
	return true


static func create(id: String) -> Dictionary:
	return {"version": 1, "id": id, "size": [8, 8, 8], "anchor": [0, 0, 0], "cells": []}


static func validate(root: String, data: Variant) -> String:
	if not data is Dictionary or data.size() != (6 if data.has("markers") else 5) or data.get("version") != 1 or not JsonFile.valid_id(data.get("id")):
		return "Invalid Prefab schema."
	if not _vector(data.get("size"), 1, MAX_DIMENSION) or not _vector(data.get("anchor"), 0, MAX_DIMENSION - 1):
		return "Invalid dimensions or anchor."
	var size := coordinate(data["size"])
	if not in_bounds(coordinate(data["anchor"]), size):
		return "Anchor must be inside the prefab."
	var markers: Variant = data.get("markers", {})
	if not markers is Dictionary:
		return "Invalid prefab markers."
	for marker in markers:
		if not JsonFile.valid_id(marker) or not _vector(markers[marker], 0, MAX_DIMENSION - 1) or not in_bounds(coordinate(markers[marker]), size):
			return "Invalid prefab marker."
	var cells: Variant = data.get("cells")
	if not cells is Array:
		return "Invalid cell list."
	var occupied: Dictionary = {}
	var checked: Dictionary = {}
	for cell in cells:
		if not cell is Dictionary or cell.size() != 3 or not _vector(cell.get("position"), 0, MAX_DIMENSION - 1) or not _integer(cell.get("orientation"), 0, 7):
			return "Invalid cell coordinates or orientation."
		var point := coordinate(cell["position"])
		if not in_bounds(point, size) or occupied.has(point):
			return "Out-of-bounds or duplicate cell."
		occupied[point] = true
		var reference: Variant = cell.get("voxel")
		if reference == AIR:
			if cell["orientation"] != 0:
				return "Air cells cannot have an orientation."
			continue
		if not JsonFile.valid_reference(reference, "voxels"):
			return "Invalid voxel reference."
		if not checked.has(reference):
			var loaded := JsonFile.read(root.path_join(reference))
			if loaded.has("error"):
				return loaded["error"]
			if not loaded["data"] is Dictionary or loaded["data"].get("id") != reference.get_file().get_basename():
				return "Invalid voxel ID."
			var resolved := Definition.resolve_geometry(root, loaded["data"])
			if resolved.has("error"):
				return resolved["error"]
			checked[reference] = true
	return ""


static func load_file(root: String, reference: String) -> Dictionary:
	if not JsonFile.valid_reference(reference, "prefabs"):
		return {"error": "Invalid Prefab reference."}
	var loaded := JsonFile.read(root.path_join(reference), 0)
	if loaded.has("error"):
		return loaded
	var error := validate(root, loaded["data"])
	if error.is_empty() and loaded["data"]["id"] != reference.get_file().get_basename():
		error = "Prefab ID must match filename."
	return loaded if error.is_empty() else {"error": error}


static func rotate(point: Vector3i, turns: int) -> Vector3i:
	for i in range(posmod(turns, 4)):
		point = Vector3i(point.z, point.y, -point.x)
	return point


# Placement uses the anchor as its pivot, without changing the saved asset.
static func placement(data: Dictionary, origin: Vector3i, turns: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var anchor := coordinate(data["anchor"])
	for cell in data["cells"]:
		var position := origin + rotate(coordinate(cell["position"]) - anchor, turns)
		var orientation := int(cell["orientation"])
		result.append({"position": components(position), "voxel": cell["voxel"],
			"orientation": 0 if cell["voxel"] == AIR else posmod(orientation + turns, 4) + (4 if orientation >= 4 else 0)})
	return result
