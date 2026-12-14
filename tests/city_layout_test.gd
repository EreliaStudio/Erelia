extends SceneTree

const Layout = preload("res://applications/server/world/city_layout.gd")


func _initialize() -> void:
	var prefab := {"anchor": [16, 1, 16], "cells": [
		{"position": [0, 1, 0], "voxel": "wood", "orientation": 0},
		{"position": [31, 4, 31], "voxel": "wood", "orientation": 0}]}
	if not Layout.fits_prefab(Layout.BUILDING_SIZE, prefab):
		_fail("centered square prefab")
		return
	prefab["cells"].append({"position": [32, 1, 16], "voxel": "air", "orientation": 0})
	if Layout.fits_prefab(Layout.BUILDING_SIZE, prefab):
		_fail("explicit air outside parcel")
		return
	if not Layout.fits_prefab(Layout.HALL_SIZE, prefab):
		_fail("larger Hall parcel")
		return
	var hall := Rect2i(128, 128, 64, 32)
	var bounds := Rect2i(0, 0, 320, 320)
	var occupied: Array[Rect2i] = []
	var first := Layout.find_site(hall, occupied, bounds, 3)
	if first != Rect2i(92, 92, 32, 32) or not occupied.is_empty():
		_fail("first clockwise parcel and no mutation")
		return
	for i in range(10):
		var next := Layout.find_site(hall, occupied, bounds, 3)
		if next.size != Layout.BUILDING_SIZE or not bounds.encloses(next) or next.grow(4).intersects(hall):
			_fail("bounded parcel and Hall clearance")
			return
		if next != Layout.find_site(hall, occupied, bounds, 3):
			_fail("repeatable fixed-orientation search")
			return
		for previous in occupied:
			if next.grow(4).intersects(previous):
				_fail("overlap or missing road clearance")
				return
		occupied.append(next)
	if Layout.find_site(hall, occupied, bounds, 1).has_area():
		_fail("first ring exhausted after ten parcels")
		return
	if Layout.find_site(hall, [], hall, 3).has_area():
		_fail("finite bounds exhausted")
		return
	print("CITY_LAYOUT_TEST_PASSED")
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
