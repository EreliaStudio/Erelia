extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]


# One level is seven voxels. Two consecutive 7 x 7 flights climb three
# then four rows, keeping a flat landing before, between and after them.
static func tile(direction: Vector2i, rise: int) -> Dictionary:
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
			if absi(offset) == 3:
				cells.append(Room.block(surface + Vector3i.UP, "stone-block"))
				cells.append(Room.block(surface + Vector3i.UP * 2, "stone-block"))
	return {"anchor": [3, 1, 3], "size": [7, 7, 7], "cells": cells}
