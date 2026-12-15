extends RefCounted

# A door exists only when its neighbor has a reciprocal door. The return
# portal occupies the cell west of the first room, outside the room count.
const SIDES := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
const ENTRY := Vector2i.LEFT
const STEP := 10
const Prefab = preload("res://shared/voxel/prefab.gd")


static func plan(count: int, seed: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = (seed + ":graph").hash()
	var graph := {Vector2i.ZERO: []}
	var bounds := Rect2i(ENTRY, Vector2i(2, 1))
	var turn := Vector2i.UP if rng.randi_range(0, 1) == 0 else Vector2i.DOWN
	for index in range(1, count):
		var parent := Vector2i.ZERO
		var point := Vector2i.RIGHT
		if index == 2:
			point = turn
		elif index == 3:
			parent = turn
			point = turn + Vector2i.RIGHT
		elif index > 3:
			var candidates: Array[Vector2i] = []
			for room: Vector2i in graph:
				if graph[room].size() >= 3:
					continue
				for direction: Vector2i in SIDES:
					var neighbor := room + direction
					if neighbor != ENTRY and not graph.has(neighbor):
						candidates.append(neighbor)
			point = candidates[rng.randi_range(0, candidates.size() - 1)]
			var choices: Array[Vector2i] = []
			for direction: Vector2i in SIDES:
				var neighbor := point + direction
				if graph.has(neighbor) and graph[neighbor].size() < 3:
					choices.append(neighbor)
			parent = choices[rng.randi_range(0, choices.size() - 1)]
		graph[point] = [parent]
		graph[parent].append(point)
		bounds = bounds.merge(Rect2i(point, Vector2i.ONE))
	# A shortcut around the entrance gives larger dungeons a second route.
	if count >= 7:
		graph[Vector2i.RIGHT].append(turn + Vector2i.RIGHT)
		graph[turn + Vector2i.RIGHT].append(Vector2i.RIGHT)
	var queue: Array[Vector2i] = [Vector2i.ZERO]
	var depth := {Vector2i.ZERO: 0}
	var cursor := 0
	while cursor < queue.size():
		var room := queue[cursor]
		cursor += 1
		for neighbor: Vector2i in graph[room]:
			if not depth.has(neighbor):
				depth[neighbor] = depth[room] + 1
				queue.append(neighbor)
	return {"graph": graph, "bounds": bounds, "last": queue.back()}


# Cut only matching openings in a private copy of the authored shell.
static func fit_doors(room: Dictionary, point: Vector2i, neighbors: Array) -> Dictionary:
	var result := room.duplicate(true)
	var cells: Dictionary = {}
	for cell in result["cells"]:
		cells[Prefab.coordinate(cell["position"])] = cell
	for side: Vector2i in SIDES:
		var open := point + side in neighbors or (point == Vector2i.ZERO and side == ENTRY)
		for offset in range(-1, 2):
			for y in range(1, 4):
				for distance in range(1, 4):
					var p := Vector3i(3 + distance * side.x - offset * side.y, y, 3 + distance * side.y + offset * side.x)
					if open:
						cells.erase(p)
					elif distance == 3 and not cells.has(p):
						cells[p] = _block(p, "stone-block")
	result["cells"] = cells.values()
	return result


static func corridor(side: Vector2i) -> Dictionary:
	var cells: Array[Dictionary] = []
	var anchor := Vector3i(2 - side.x, 1, 2 - side.y)
	for row in range(3):
		for offset in range(-2, 3):
			var p := Vector3i(anchor.x + (row - 1) * side.x - offset * side.y, 0, anchor.z + (row - 1) * side.y + offset * side.x)
			cells.append(_block(p, "wood-block"))
			if absi(offset) == 2:
				cells.append(_block(p + Vector3i.UP, "stone-block"))
	return {"anchor": Prefab.components(anchor), "size": [2 * anchor.x + 1, 5, 2 * anchor.z + 1], "cells": cells}


static func _block(p: Vector3i, material: String) -> Dictionary:
	return {"position": Prefab.components(p), "voxel": "voxels/" + material + ".json", "orientation": 0}
