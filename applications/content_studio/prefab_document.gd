extends RefCounted

const Prefab = preload("res://shared/voxel/prefab.gd")
const HISTORY_LIMIT := 64

var id := "new-prefab"
var size := Vector3i(8, 8, 8)
var anchor := Vector3i.ZERO
var cells: Dictionary = {}
var markers: Dictionary = {}
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []


func load_data(data: Dictionary) -> void:
	id = data["id"]
	_restore(data)
	_undo.clear()
	_redo.clear()


func snapshot(sorted: bool = true) -> Dictionary:
	var entries: Array = []
	var positions := cells.keys()
	if sorted:
		positions.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
			if a.y != b.y:
				return a.y < b.y
			if a.z != b.z:
				return a.z < b.z
			return a.x < b.x)
	for point in positions:
		var cell: Dictionary = cells[point]
		entries.append({"position": Prefab.components(point), "voxel": cell["voxel"], "orientation": cell["orientation"]})
	var data := {"version": 1, "id": id, "size": Prefab.components(size),
		"anchor": Prefab.components(anchor), "cells": entries}
	if not markers.is_empty():
		data["markers"] = markers.duplicate(true)
	return data


func _restore(data: Dictionary) -> void:
	size = Prefab.coordinate(data["size"])
	anchor = Prefab.coordinate(data["anchor"])
	markers = data.get("markers", {}).duplicate(true)
	cells.clear()
	for cell in data["cells"]:
		cells[Prefab.coordinate(cell["position"])] = {"voxel": cell["voxel"], "orientation": int(cell["orientation"])}


# History stores a single changed cell or metadata value, not a full volume.
func _record(change: Dictionary) -> void:
	_undo.append(change)
	if _undo.size() > HISTORY_LIMIT:
		_undo.pop_front()
	_redo.clear()


func _apply(change: Dictionary, side: String) -> void:
	var value: Variant = change[side]
	match change["kind"]:
		"cell":
			var point: Vector3i = change["point"]
			if value == null:
				cells.erase(point)
			else:
				cells[point] = value
		"size":
			size = value
		"anchor":
			anchor = value
		"markers":
			markers = value.duplicate(true)


func put(point: Vector3i, voxel: String, orientation: int) -> bool:
	if not Prefab.in_bounds(point, size) or orientation < 0 or orientation > 7:
		return false
	var cell := {"voxel": voxel, "orientation": 0 if voxel == Prefab.AIR else orientation}
	var previous: Variant = cells.get(point)
	if previous == cell:
		return false
	var change := {"kind": "cell", "point": point, "before": previous, "after": cell}
	_record(change)
	_apply(change, "after")
	return true


func erase(point: Vector3i) -> bool:
	if not cells.has(point):
		return false
	var change := {"kind": "cell", "point": point, "before": cells[point], "after": null}
	_record(change)
	_apply(change, "after")
	return true


func resize(value: Vector3i) -> bool:
	if value == size or not Prefab.in_bounds(anchor, value):
		return false
	for point in cells:
		if not Prefab.in_bounds(point, value):
			return false
	for point in markers.values():
		if not Prefab.in_bounds(Prefab.coordinate(point), value):
			return false
	var change := {"kind": "size", "before": size, "after": value}
	_record(change)
	_apply(change, "after")
	return true


func set_anchor(value: Vector3i) -> bool:
	if value == anchor or not Prefab.in_bounds(value, size):
		return false
	var change := {"kind": "anchor", "before": anchor, "after": value}
	_record(change)
	_apply(change, "after")
	return true


func set_markers(value: Dictionary) -> bool:
	if value == markers:
		return false
	var change := {"kind": "markers", "before": markers.duplicate(true), "after": value.duplicate(true)}
	_record(change)
	_apply(change, "after")
	return true


func undo() -> bool:
	if _undo.is_empty():
		return false
	var change: Dictionary = _undo.pop_back()
	_apply(change, "before")
	_redo.append(change)
	return true


func redo() -> bool:
	if _redo.is_empty():
		return false
	var change: Dictionary = _redo.pop_back()
	_apply(change, "after")
	_undo.append(change)
	return true
