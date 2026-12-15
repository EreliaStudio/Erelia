extends SceneTree

const Layout = preload("res://applications/server/world/city_layout.gd")


func _initialize() -> void:
	if Layout.HALL_SIZE != Vector2i(32, 32) or Layout.BUILDING_SIZE != Vector2i(16, 16):
		_fail("compact parcel dimensions")
		return
	var prefab := {"anchor": [8, 1, 8], "cells": [
		{"position": [0, 1, 0], "voxel": "wood", "orientation": 0},
		{"position": [15, 4, 15], "voxel": "wood", "orientation": 0}]}
	if not Layout.fits_prefab(Layout.BUILDING_SIZE, prefab):
		_fail("centered square prefab")
		return
	prefab["cells"].append({"position": [16, 1, 8], "voxel": "air", "orientation": 0})
	if Layout.fits_prefab(Layout.BUILDING_SIZE, prefab):
		_fail("explicit air outside parcel")
		return
	if not Layout.fits_prefab(Layout.HALL_SIZE, prefab):
		_fail("larger Hall parcel")
		return
	var hall := Rect2i(128, 128, 32, 32)
	var bounds := Rect2i(0, 0, 320, 320)
	var occupied: Array[Rect2i] = []
	var first := Layout.find_site(hall, occupied, bounds)
	if not first.has_area() or not occupied.is_empty():
		_fail("first adjacent parcel and no mutation")
		return
	var protected_road := {first.get_center(): true}
	var road_cost := func(parcel: Rect2i) -> int: return -1 if Layout.intersects_road(parcel, protected_road) else 0
	var rerouted := Layout.find_site(hall, occupied, bounds, 4, road_cost)
	if not rerouted.has_area() or Layout.intersects_road(rerouted, protected_road):
		_fail("preserve existing road during city expansion")
		return
	var preferred := func(parcel: Rect2i) -> int: return 0 if parcel.position.x >= hall.end.x else 100
	var east := Layout.find_site(hall, occupied, bounds, 4, preferred)
	if east.position.x < hall.end.x:
		_fail("terrain preference overrides symmetric layout")
		return
	var east_only := Rect2i(hall.position, Vector2i(32 + 20 * 3, 32))
	var chain: Array[Rect2i] = []
	for i in range(3):
		var next := Layout.find_site(hall, chain, east_only)
		if next.position != Vector2i(hall.end.x + 4 + 20 * i, hall.position.y + 8):
			_fail("grow along current city edge without concentric rings")
			return
		chain.append(next)
	if Layout.find_site(hall, chain, east_only).has_area():
		_fail("finite corridor exhausted")
		return
	for i in range(10):
		var next := Layout.find_site(hall, occupied, bounds)
		if next.size != Layout.BUILDING_SIZE or not bounds.encloses(next) or next.grow(4).intersects(hall):
			_fail("bounded parcel and Hall clearance")
			return
		if next != Layout.find_site(hall, occupied, bounds):
			_fail("repeatable fixed-orientation search")
			return
		for previous in occupied:
			if next.grow(4).intersects(previous):
				_fail("overlap or missing road clearance")
				return
		occupied.append(next)
	if Layout.find_site(hall, [], hall).has_area():
		_fail("finite bounds exhausted")
		return
	var sample := func(x: int, _z: int) -> Dictionary: return {"height": 0 if x < 32 else 48}
	if Layout.preparation_cost(Rect2i(0, 0, 32, 32), sample, 48) <= Layout.preparation_cost(Rect2i(32, 0, 32, 32), sample, 48):
		_fail("prefer solid terrain over void")
		return
	print("CITY_LAYOUT_TEST_PASSED")
	quit(0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
