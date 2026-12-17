extends RefCounted

const Octotile = preload("res://shared/voxel/dungeon_octotile.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]


# Ports point out of the cell. The final horizontal port is uphill on stairs.
# Geometry depends on open faces, independent of which way travel is allowed.
static func tile(ports: Array[Vector3i], rise: int = 0, profile: Dictionary = {}, seed: String = "") -> Dictionary:
	if rise:
		var uphill := ports.back() as Vector3i
		return _flight(Vector2i(uphill.x, uphill.z), rise)
	return Octotile.passage(ports, Octotile.default_profile("corridor") if profile.is_empty() else profile, seed)


# One level is seven voxels. Two consecutive 7 x 7 flights climb three
# then four rows, keeping a flat landing before, between and after them.
static func _flight(direction: Vector2i, rise: int) -> Dictionary:
	var cells: Array[Dictionary] = []
	var side := Vector2i(-direction.y, direction.x)
	var first := (Room.SIDE - rise) / 2
	for row in range(Room.SIDE):
		var height := clampi(row + 1 - first, 0, rise)
		var stair := row >= first and row < first + rise
		for offset in range(-3, 4):
			var p := Vector2i(3, 3) + direction * (row - 3) + side * offset
			var surface := Vector3i(p.x, height, p.y)
			for y in range(height):
				cells.append(Room.block(Vector3i(p.x, y, p.y), "stone-block"))
			if stair:
				cells.append(Room.block(surface, "stone-stair", DIRECTIONS.find(direction)))
			else:
				cells.append(Room.block(surface, "wood-block"))
			# Follow the grade with an enclosed shell. Five voxels above
			# the surface leaves four clear voxels of headroom for step-up probes while
			# preventing stair landings from opening onto the void.
			if absi(offset) == 3:
				for y in range(1, 5):
					cells.append(Room.block(surface + Vector3i.UP * y, "stone-block"))
			cells.append(Room.block(surface + Vector3i.UP * 5, "stone-block"))
	return {"anchor": [3, 1, 3], "size": [7, rise + 6, 7], "cells": cells, "flight": {"direction": direction, "rise": rise}}
