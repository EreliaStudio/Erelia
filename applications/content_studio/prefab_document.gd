extends RefCounted

const Prefab = preload("res://shared/voxel/prefab.gd")
const HISTORY_LIMIT := 64

var id := "new-prefab"
var size := Vector3i(8, 8, 8)
var anchor := Vector3i.ZERO
var cells: Dictionary = {}
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []


func load_data(data: Dictionary) -> void:
	id = data["id"]
	_restore(data)
	_undo.clear()
	_redo.clear()


func snapshot() -> Dictionary:
	var entries: Array = []
	var positions := cells.keys()
	positions.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		if a.z != b.z:
			return a.z < b.z
		return a.x < b.x)
	for point in positions:
		var cell: Dictionary = cells[point]
		entries.append({"position": Prefab.components(point), "voxel": cell["voxel"], "orientation": cell["orientation"]})
	return {"version": 1, "id": id, "size": Prefab.components(size),
		"anchor": Prefab.components(anchor), "cells": entries}


func _restore(data: Dictionary) -> void:
	size = Prefab.coordinate(data["size"])
	anchor = Prefab.coordinate(data["anchor"])
	cells.clear()
	for cell in data["cells"]:
		cells[Prefab.coordinate(cell["position"])] = {"voxel": cell["voxel"], "orientation": int(cell["orientation"])}


func _record() -> void:
	_undo.append(snapshot())
	if _undo.size() > HISTORY_LIMIT:
		_undo.pop_front()
	_redo.clear()


func put(point: Vector3i, voxel: String, orientation: int) -> bool:
	if not Prefab.in_bounds(point, size) or orientation < 0 or orientation > 7:
		return false
	if not cells.has(point) and cells.size() >= Prefab.MAX_CELLS:
		return false
	var cell := {"voxel": voxel, "orientation": orientation}
	if cells.get(point, {}) == cell:
		return false
	_record()
	cells[point] = cell
	return true


func erase(point: Vector3i) -> bool:
	if not cells.has(point):
		return false
	_record()
	cells.erase(point)
	return true


func resize(value: Vector3i) -> bool:
	if value == size or not Prefab.in_bounds(anchor, value):
		return false
	if value.x > Prefab.MAX_DIMENSION or value.y > Prefab.MAX_DIMENSION or value.z > Prefab.MAX_DIMENSION:
		return false
	for point in cells:
		if not Prefab.in_bounds(point, value):
			return false
	_record()
	size = value
	return true


func set_anchor(value: Vector3i) -> bool:
	if value == anchor or not Prefab.in_bounds(value, size):
		return false
	_record()
	anchor = value
	return true


func undo() -> bool:
	if _undo.is_empty():
		return false
	_redo.append(snapshot())
	_restore(_undo.pop_back())
	return true


func redo() -> bool:
	if _redo.is_empty():
		return false
	_undo.append(snapshot())
	_restore(_redo.pop_back())
	return true
