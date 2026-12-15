extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]


# Ports point out of the cell. The final horizontal port is uphill on stairs.
# Geometry depends on open faces, independent of which way travel is allowed.
static func tile(ports: Array[Vector3i], rise: int = 0) -> Dictionary:
	if rise:
		var uphill := ports.back() as Vector3i
		return _flight(Vector2i(uphill.x, uphill.z), rise)
	var cells: Array[Dictionary] = []
	var shaft := Vector3i.DOWN in ports
	for x in range(-3, 4):
		for z in range(-3, 4):
			var radius := maxi(absi(x), absi(z))
			var point := Vector3i(3 + x, 0, 3 + z)
			if shaft:
				if radius == 2:
					for y in range(Room.SIDE):
						cells.append(Room.block(point + Vector3i.UP * y, "stone-block"))
				continue
			cells.append(Room.block(point, "wood-block"))
			if radius != 3:
				continue
			var side := Vector3i(signi(x), 0, 0) if absi(x) == 3 else Vector3i(0, 0, signi(z))
			if side in ports and mini(absi(x), absi(z)) < 3:
				continue
			for y in range(1, 5 if Vector3i.UP in ports else 3):
				cells.append(Room.block(point + Vector3i.UP * y, "stone-block"))
	return {"anchor": [3, 1, 3], "size": [7, 7, 7], "cells": cells}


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
			if absi(offset) == 3:
				cells.append(Room.block(surface + Vector3i.UP, "stone-block"))
				cells.append(Room.block(surface + Vector3i.UP * 2, "stone-block"))
	return {"anchor": [3, 1, 3], "size": [7, 7, 7], "cells": cells}
