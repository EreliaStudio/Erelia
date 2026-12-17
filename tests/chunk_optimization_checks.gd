extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const View = preload("res://applications/client/exploration_view.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Stream = preload("res://applications/server/world/exploration_stream.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const EntityRegistry = preload("res://applications/server/world/entity_registry.gd")
const EntityDefinition = preload("res://shared/entities/entity_definition.gd")
const Registry = preload("res://applications/server/world/world_registry.gd")
const Config = preload("res://shared/world_config.gd")


static func run(tree: SceneTree, renderer: Renderer, catalog: Dictionary) -> String:
	var codes: Dictionary = catalog["codes"]
	if not _prisms(renderer, codes["voxels/grass-block.json"]):
		return "merged winding, orientation, repeated UVs or texture layers"
	if not _mixed(renderer, codes):
		return "seams, partial blockers, portal or server/client agreement"
	var view := View.new()
	tree.root.add_child(view)
	var streamed := await _stream(tree, view, codes["voxels/stone-block.json"])
	view.free()
	if not streamed:
		return "streamed empty terrain, revisions, replacement or accounting"
	if not _interest():
		return "interest priority or retirement after direction reversal"
	if not await _retirement(tree):
		return "idle world lifecycle"
	print("CHUNK_OPTIMIZATION_CHECKS_PASSED")
	return ""


# Non-square boxes expose swapped UV axes that a 16x16 plane can hide.
static func _prisms(renderer: Renderer, base: int) -> bool:
	var size := Vector3i(3, 5, 7)
	for rotation in range(8):
		var bytes := Chunk.empty()
		for y in range(size.y):
			for z in range(size.z):
				for x in range(size.x):
					bytes.encode_u16(Chunk.index(Vector3i(x, y, z)) * 2, base + rotation)
		var baked := renderer.prepare(bytes)
		if baked["surfaces"].size() != 1 or baked["faces"] != renderer.geometry.faces(bytes):
			return false
		var arrays: Array = baked["surfaces"][""]
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var layers: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if vertices.size() != 24 or indices.size() != 36 or layers.size() != 24:
			return false
		for i in range(0, indices.size(), 3):
			var a := indices[i]
			var b := indices[i + 1]
			var c := indices[i + 2]
			var normal := (vertices[c] - vertices[a]).cross(vertices[b] - vertices[a]).normalized()
			if normal != arrays[Mesh.ARRAY_NORMAL][a] or (vertices[a] - Vector3(size) * 0.5).dot(normal) <= 0.0:
				return false
			var polygon: Dictionary = renderer.visual._outer[base + rotation][Vector3i(normal)][0]
			for corner in range(3):
				var j := indices[i + corner]
				if layers[j].x != renderer._layers[polygon["material"]] or vertices[j] != baked["faces"][i + corner]:
					return false
				for k in [a, b, c]:
					var edge: Vector3 = vertices[j] - vertices[k]
					if not is_equal_approx(uv[j].distance_to(uv[k]), edge.length()):
						return false
		# Compare the signs of both texture gradients with the source face.
		for i in range(0, vertices.size(), 4):
			var side := Vector3i(arrays[Mesh.ARRAY_NORMAL][i])
			var corners: Array = renderer.visual._outer[base + rotation][side][0]["vertices"]
			for j in range(4):
				var source: Vector2 = corners[j]["uv"]
				var expected := Vector2(source.x, 1.0 - source.y)
				if vertices[i + j] != corners[j]["position"] * Vector3(size) or uv[i + j].sign() != expected:
					return false
	return true


# Compare oriented surface area by supporting plane with the original
# polygon clipper forced on for every cell, including all six boundaries.
static func _areas(faces: PackedVector3Array) -> Dictionary:
	var areas := {}
	for i in range(0, faces.size(), 3):
		var normal := (faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i])
		var key := Plane(normal.normalized(), faces[i])
		areas[key] = float(areas.get(key, 0.0)) + normal.length() * 0.5
	return areas


static func _mixed(renderer: Renderer, codes: Dictionary) -> bool:
	var reference: Geometry = renderer.geometry.fork()
	reference._cubes = reference._cubes.duplicate()
	reference._cubes.fill(0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9876
	var bytes := Chunk.empty()
	for i in range(Chunk.CELL_COUNT):
		if rng.randi_range(0, 4) == 0:
			bytes.encode_u16(2 * i, codes["voxels/stone-block.json"])
	var neighbors := {}
	for side: Vector3i in Geometry.DIRECTIONS:
		var axis := side.abs().max_axis_index()
		var p := Vector3i(5, 7, 9)
		p[axis] = 15 if side[axis] > 0 else 0
		bytes.encode_u16(Chunk.index(p) * 2, codes["voxels/grass-block.json"])
		var neighbor := Chunk.empty()
		if Chunk.touches(bytes, neighbor, side):
			return false
		neighbor.encode_u16(Chunk.index(p - side * 15) * 2, codes["voxels/stone-slab.json"])
		if not Chunk.touches(bytes, neighbor, side) or not Chunk.touches(neighbor, bytes, -side):
			return false
		neighbors[side] = neighbor
	for i in range(8):
		for z in range(4):
			var kind: String = ["portal", "wood-stair", "grass-slope", "grass-block"][z]
			bytes.encode_u16(Chunk.index(Vector3i(i + 2, 6, z + 6)) * 2, int(codes["voxels/" + kind + ".json"]) + i)
	var prepared := renderer.prepare(bytes, neighbors)
	if prepared["surfaces"].size() != 2 or prepared["faces"] != renderer.geometry.faces(bytes, neighbors):
		return false
	if not renderer.prepare(bytes, neighbors, false)["faces"].is_empty():
		return false
	var expected := _areas(reference.faces(bytes, neighbors))
	var actual := _areas(prepared["faces"])
	if actual.size() != expected.size():
		return false
	for plane in expected:
		if not actual.has(plane) or not is_equal_approx(expected[plane], actual[plane]):
			return false
	return true


static func _wait(tree: SceneTree, view: View) -> bool:
	var end := Time.get_ticks_msec() + 5000
	while not view._dirty_chunks.is_empty() and Time.get_ticks_msec() < end:
		await tree.process_frame
	return view._dirty_chunks.is_empty()


static func _stream(tree: SceneTree, view: View, code: int) -> bool:
	view.change_world("sample")
	view._extent = Vector3i(32, 16, 16)
	var center := Vector3(8, 8, 8)
	var left := {"world_id": "sample", "coordinate": [0, 0, 0], "cells": Chunk.wire(Chunk.empty())}
	view.apply_event("exploration.chunk", left)
	if not view._region_known(center) or not view._chunks.is_empty():
		return false
	view.apply_event("exploration.unload", left)
	if view._region_known(center):
		return false
	var solid := Chunk.empty()
	for i in range(Chunk.CELL_COUNT):
		solid.encode_u16(2 * i, code)
	left["cells"] = Chunk.wire(solid)
	var right := {"world_id": "sample", "coordinate": [1, 0, 0], "cells": left["cells"]}
	view.apply_event("exploration.chunk", left)
	view._flush_meshes()
	view.apply_event("exploration.chunk", right)
	view.apply_event("exploration.unload", right)
	view.apply_event("exploration.chunk", right)
	if view._region_known(center) or not await _wait(tree, view) or view.triangle_counts() != Vector2i(20, 20):
		return false
	view.apply_event("exploration.unload", left)
	if not await _wait(tree, view) or view.triangle_counts() != Vector2i(12, 12):
		return false
	view.apply_event("exploration.chunk", left)
	view._flush_meshes()
	view.change_world("replacement")
	left["world_id"] = "replacement"
	view.apply_event("exploration.chunk", left)
	return await _wait(tree, view) and view._chunks.size() == 1 and view.triangle_counts() == Vector2i(12, 12)


static func _interest() -> bool:
	var store := Store.new()
	store.terrain.dimensions = Vector3i(256, 96, 256)
	var entities := EntityRegistry.new()
	var entity := entities.spawn(EntityDefinition.new("hero", EntityDefinition.HERO, "hero", "Hero"), "test", Vector3.ZERO, "test-account", store)
	var observer := Observer.new(entity)
	observer.motion.position = Vector3(128, 48, 128)
	observer.interest(store)
	observer.sent = observer.wanted.duplicate()
	if observer.sent.size() != 75:
		return false
	observer.motion.position.x += 16
	observer.interest(store)
	if observer.retiring.size() != 15:
		return false
	observer.motion.position.x -= 16
	observer.interest(store)
	if not observer.retiring.is_empty():
		return false
	observer.motion.position = Vector3.ZERO
	observer.interest(store, Vector3i(4, 2, 4))
	var last := -1
	for coordinate in observer.ordered_interest:
		if int(observer.wanted[coordinate]) < last:
			return false
		last = int(observer.wanted[coordinate])
	var valid: bool = observer.ordered_interest.size() == 75 and observer.ordered_interest[0] == Vector3i.ZERO
	entities.close()
	return valid


static func _retirement(tree: SceneTree) -> bool:
	var worlds := Registry.new()
	var world := Registry.World.new(Registry.Definition.new("test", "Test", "seed", Config.create("test", "Test")))
	worlds._worlds["test"] = world
	var stream := Stream.new()
	if not stream.configure("res://content").is_empty() or not (await stream.prepare(world, worlds, tree)).is_empty():
		return false
	var original: Store = stream._stores["test"]
	var bytes := original.terrain.generate(Vector3i.ZERO)
	world.members["test"] = Registry.Player.new("test", "Tester", "test")
	stream._retire_idle(worlds, 1)
	stream._retire_idle(worlds, Stream.IDLE_USEC + 1)
	if not stream._stores.has("test"):
		return false
	world.members.clear()
	stream._retire_idle(worlds, Stream.IDLE_USEC + 2)
	stream._retire_idle(worlds, 2 * Stream.IDLE_USEC + 2)
	var removed := stream._stores.is_empty()
	var error := await stream.prepare(world, worlds, tree)
	var restored: bool = error.is_empty() and stream._stores["test"] != original and stream._stores["test"].terrain.generate(Vector3i.ZERO) == bytes
	stream.shutdown(worlds)
	return removed and restored
