extends RefCounted

const Prefab = preload("res://shared/voxel/prefab.gd")
const HISTORY_LIMIT := 64
# Bound work and history memory even for very large sparse prefabs.
const MAX_BRUSH_CELLS := 4096

var id := "new-prefab"
var size := Vector3i(8, 8, 8)
var anchor := Vector3i.ZERO
var cells: Dictionary = {}
var markers: Dictionary = {}
# Loaded prefabs are bounded in local coordinates. A new signed workspace
# draft has no bounds until it is captured as a v1 prefab.
var bounded := true
var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []


func load_data(data: Dictionary) -> void:
	id = data["id"]
	bounded = true
	_restore(data)
	_undo.clear()
	_redo.clear()


func load_draft(draft_id: String = "new-prefab") -> void:
	id = draft_id
	size = Vector3i.ZERO
	anchor = Vector3i.ZERO
	cells.clear()
	markers.clear()
	bounded = false
	_undo.clear()
	_redo.clear()


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func cell_count() -> int:
	return cells.size()


func marker_count() -> int:
	return markers.size()


func is_bounded() -> bool:
	return bounded


func _in_bounds(point: Vector3i) -> bool:
	return not bounded or Prefab.in_bounds(point, size)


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
		"volume":
			for point: Vector3i in value:
				if value[point] == null:
					cells.erase(point)
				else:
					cells[point] = value[point]
		"size":
			size = value
		"anchor":
			anchor = value
		"markers":
			markers = value.duplicate(true)


func put(point: Vector3i, voxel: String, orientation: int) -> bool:
	if not _in_bounds(point) or orientation < 0 or orientation > 7:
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


# Inclusive corners, independent of selection direction. One undo entry per
# operation; erase removes the sparse entry, whereas AIR explicitly carves.
func edit_volume(first: Vector3i, last: Vector3i, voxel: String, orientation: int, remove: bool) -> String:
	if bounded and (not Prefab.in_bounds(first, size) or not Prefab.in_bounds(last, size)):
		return "Both brush corners must be inside the prefab."
	if not remove and (voxel.is_empty() or orientation < 0 or orientation > 7):
		return "Select a voxel and a valid orientation."
	var low := Vector3i(mini(first.x, last.x), mini(first.y, last.y), mini(first.z, last.z))
	var high := Vector3i(maxi(first.x, last.x), maxi(first.y, last.y), maxi(first.z, last.z))
	var span := high - low + Vector3i.ONE
	# Check each axis before multiplying to avoid overflow of huge selections.
	if maxi(span.x, maxi(span.y, span.z)) > MAX_BRUSH_CELLS or span.x * span.y * span.z > MAX_BRUSH_CELLS:
		return "Brush volume exceeds %d cells." % MAX_BRUSH_CELLS
	var after_cell: Variant = null if remove else {"voxel": voxel, "orientation": 0 if voxel == Prefab.AIR else orientation}
	var before: Dictionary = {}
	var after: Dictionary = {}
	for y in range(low.y, high.y + 1):
		for z in range(low.z, high.z + 1):
			for x in range(low.x, high.x + 1):
				var point := Vector3i(x, y, z)
				var previous: Variant = cells.get(point)
				if previous != after_cell:
					before[point] = previous
					after[point] = after_cell
	if after.is_empty():
		return "No cells changed."
	var change := {"kind": "volume", "before": before, "after": after}
	_record(change)
	_apply(change, "after")
	return ""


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
