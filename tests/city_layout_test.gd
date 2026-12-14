extends SceneTree

const Layout = preload("res://applications/server/world/city_layout.gd")


func _initialize() -> void:
	var mask: Array[Vector2i] = [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1)]
	var duplicate: Array[Vector2i] = [Vector2i.ZERO, Vector2i.ZERO]
	if not Layout.valid_footprint(mask) or Layout.valid_footprint(duplicate):
		_fail("footprint uniqueness")
		return
	var prefab := {"anchor": [2, 1, 2], "cells": [
		{"position": [2, 1, 2], "voxel": "wood", "orientation": 0},
		{"position": [3, 4, 2], "voxel": "wood", "orientation": 0},
		{"position": [2, 0, 3], "voxel": "air", "orientation": 0}]}
	if not Layout.fits_prefab(mask, prefab):
		_fail("anchored irregular mask and vertical levels")
		return
	prefab["cells"].append({"position": [3, 1, 3], "voxel": "air", "orientation": 0})
	if Layout.fits_prefab(mask, prefab):
		_fail("air outside irregular footprint")
		return
	var center := Vector2i(5, 5)
	var bounds := Rect2i(0, 0, 11, 11)
	var occupied: Dictionary = {}
	for z in range(4, 7):
		for x in range(4, 7):
			occupied[Vector2i(x, z)] = true
	var original := occupied.duplicate()
	var single: Array[Vector2i] = [Vector2i.ZERO]
	var first := Layout.find_site(center, single, occupied, bounds, 5)
	if first.get("origin") != Vector2i(2, 2) or occupied != original:
		_fail("nearest ring, clockwise tie-break, no mutation")
		return
	var a := Layout.find_site(center, mask, occupied, bounds, 5)
	if a.is_empty() or a != Layout.find_site(center, mask, occupied, bounds, 5):
		_fail("repeatable irregular placement")
		return
	for point: Vector2i in a["cells"]:
		if not bounds.has_point(point):
			_fail("world boundary")
			return
		for existing: Vector2i in original:
			var delta := (point - existing).abs()
			if maxi(delta.x, delta.y) <= 1:
				_fail("street clearance")
				return
		occupied[point] = true
	var b := Layout.find_site(center, mask, occupied, bounds, 5)
	if b.is_empty() or b["origin"] == a["origin"]:
		_fail("next completed project gets a different site")
		return
	for point: Vector2i in b["cells"]:
		if occupied.has(point):
			_fail("overlapping projects")
			return
	var line: Array[Vector2i] = [Vector2i.ZERO, Vector2i(1, 0)]
	var rotated := Layout.find_site(Vector2i.ZERO, line, {}, Rect2i(0, 0, 1, 2), 0, 0)
	if rotated.get("turns") != 3 or rotated.get("cells", []).size() != 2:
		_fail("quarter-turn to fit a narrow site")
		return
	if not Layout.find_site(center, mask, original, bounds, 0).is_empty():
		_fail("bounded search exhaustion")
		return
	print("CITY_LAYOUT_TEST_PASSED")
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
