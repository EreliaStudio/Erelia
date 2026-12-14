extends RefCounted

# Horizontal grid coordinates use X/Z, with Z stored in Vector2i.y.
# Footprints are relative to the shared prefab anchor and include reserved air.
const Prefab = preload("res://shared/voxel/prefab.gd")


static func valid_footprint(footprint: Array[Vector2i]) -> bool:
	var seen: Dictionary = {}
	for cell in footprint:
		if seen.has(cell):
			return false
		seen[cell] = true
	return seen.has(Vector2i.ZERO)


# The prefab must already have passed Prefab.validate. Explicit air also
# belongs to its footprint, because it modifies the world.
static func fits_prefab(footprint: Array[Vector2i], prefab: Dictionary) -> bool:
	if not valid_footprint(footprint):
		return false
	var reserved: Dictionary = {}
	for cell in footprint:
		reserved[cell] = true
	var anchor := Prefab.coordinate(prefab["anchor"])
	for cell in prefab["cells"]:
		var relative := Prefab.coordinate(cell["position"]) - anchor
		if not reserved.has(Vector2i(relative.x, relative.z)):
			return false
	return true


# Search clockwise square rings around the Hall. Inputs are immutable here;
# callers reserve the returned cells only after committing the project.
# Bounds describe the finite world, not its current natural island edge.
# An empty result means no candidate within the caller's search budget.
static func find_site(center: Vector2i, footprint: Array[Vector2i], occupied: Dictionary, bounds: Rect2i, max_radius: int, clearance: int = 1) -> Dictionary:
	if not bounds.has_point(center) or max_radius < 0 or clearance < 0 or not valid_footprint(footprint):
		return {}
	var variants: Array[Array] = []
	for turns in range(4):
		var rotated: Array[Vector2i] = []
		for cell in footprint:
			var point := Prefab.rotate(Vector3i(cell.x, 0, cell.y), turns)
			rotated.append(Vector2i(point.x, point.z))
		variants.append(rotated)
	var limit := mini(max_radius, maxi(maxi(center.x - bounds.position.x, bounds.end.x - 1 - center.x), maxi(center.y - bounds.position.y, bounds.end.y - 1 - center.y)))
	for radius in range(limit + 1):
		for offset in _ring(radius):
			var origin := center + offset
			if not bounds.has_point(origin):
				continue
			for turns in range(4):
				var cells: Array[Vector2i] = []
				for relative: Vector2i in variants[turns]:
					var point := origin + relative
					if not _available(point, occupied, bounds, clearance):
						break
					cells.append(point)
				if cells.size() == footprint.size():
					return {"origin": origin, "turns": turns, "cells": cells}
	return {}


static func _available(point: Vector2i, occupied: Dictionary, bounds: Rect2i, clearance: int) -> bool:
	if not bounds.has_point(point):
		return false
	for z in range(-clearance, clearance + 1):
		for x in range(-clearance, clearance + 1):
			if occupied.has(point + Vector2i(x, z)):
				return false
	return true


static func _ring(radius: int) -> Array[Vector2i]:
	var points: Array[Vector2i] = []
	if radius == 0:
		points.append(Vector2i.ZERO)
		return points
	for x in range(-radius, radius):
		points.append(Vector2i(x, -radius))
	for z in range(-radius, radius):
		points.append(Vector2i(radius, z))
	for x in range(radius, -radius, -1):
		points.append(Vector2i(x, radius))
	for z in range(radius, -radius, -1):
		points.append(Vector2i(-radius, z))
	return points
