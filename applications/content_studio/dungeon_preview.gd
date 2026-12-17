extends VBoxContainer

const Chunk = preload("res://shared/voxel/chunk.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")

var _image_view := TextureRect.new()
var _description := Label.new()
var _cutaway := CheckBox.new()
var _floor := SpinBox.new()
var _export := FileDialog.new()
var _placements: Array = []
var _workspace := ""
var _image: Image
var _summary := ""
var _maximum_floor := 0
var _minimum_y := 0
var _resolution := Vector2i(1280, 900)


func _ready() -> void:
	var toolbar := HBoxContainer.new()
	add_child(toolbar)
	_cutaway.text = "Cutaway"
	_cutaway.button_pressed = true
	toolbar.add_child(_cutaway)
	_cutaway.toggled.connect(func(_value: bool) -> void: refresh())
	var label := Label.new()
	label.text = "Maximum floor"
	toolbar.add_child(label)
	_floor.step = 1
	toolbar.add_child(_floor)
	_floor.value_changed.connect(func(_value: float) -> void: refresh())
	var button := Button.new()
	button.text = "Export PNG"
	button.pressed.connect(func() -> void:
		if _image != null:
			_export.popup_centered_ratio(0.65))
	toolbar.add_child(button)
	_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_description)
	_image_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_image_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_image_view.custom_minimum_size = Vector2(320, 280)
	_image_view.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(_image_view)
	_export.access = FileDialog.ACCESS_FILESYSTEM
	_export.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_export.add_filter("*.png")
	_export.current_file = "erelia-dungeon.png"
	_export.file_selected.connect(func(path: String) -> void:
		if export_png(path) != OK:
			_description.text = "Could not export PNG.")
	add_child(_export)


func show_placements(workspace: String, placements: Array, summary: String) -> void:
	_workspace = workspace
	_placements = placements
	_summary = summary
	var min_y := 2147483647
	var max_y := -2147483647
	for placement in placements:
		min_y = mini(min_y, placement.origin.y)
		max_y = maxi(max_y, placement.origin.y)
	_minimum_y = min_y if not placements.is_empty() else 0
	_maximum_floor = maxi(0, ceili(float(max_y - _minimum_y) / 7.0))
	_floor.max_value = _maximum_floor
	_floor.set_value_no_signal(_maximum_floor)
	refresh()


# Inspect the actual chunks of a generated world, not a second plan with
# a studio-only seed. Decode each module's server voxel codes/orientations.
func show_world_dungeon(workspace: String, terrain: RefCounted, references: Array, site: Dictionary) -> String:
	var result := world_placements(terrain, references, site)
	if result.has("error"):
		clear(result.error)
		return result.error
	_resolution = Vector2i(2048, 1440)
	show_placements(workspace, result.placements,
		"%s | %s | %d rooms | %d floors | %d junctions | %d decorations | World seed: %s" % [
			site.id, site.definition, site.rooms, site.floors, site.junctions.size(), site.decorations.size(), terrain.seed])
	return ""


static func world_placements(terrain: RefCounted, references: Array, site: Dictionary) -> Dictionary:
	if not site.has("modules") or site.modules.is_empty():
		return {"error": "No generated dungeon module geometry."}
	var chunks: Dictionary = {}
	var placements: Array[Dictionary] = []
	for module in site.modules:
		var origin: Vector3i = module.origin
		var anchor := Vector3i(3, 1, 3)
		var cells: Array[Dictionary] = []
		var size: Vector3i = module.size
		for y in range(size.y):
			for z in range(size.z):
				for x in range(size.x):
					var local := Vector3i(x, y, z)
					var point := origin + local - anchor
					var coordinate := Chunk.coordinate(Vector3(point))
					if not chunks.has(coordinate):
						chunks[coordinate] = terrain.generate(coordinate)
					var bytes: PackedByteArray = chunks[coordinate]
					if bytes.size() != Chunk.BYTE_COUNT:
						return {"error": "Missing generated dungeon chunk: " + str(coordinate)}
					var code := Chunk.cell(bytes, point - coordinate * Chunk.SIDE)
					if code == 0:
						continue
					var index := (code - 1) / 8
					if index >= references.size():
						return {"error": "Unknown generated dungeon voxel code."}
					cells.append({"position": Prefab.components(local), "voxel": references[index], "orientation": (code - 1) % 8})
		placements.append({"origin": origin, "prefab": {"id": "world-module" if module.cutaway else "", "size": Prefab.components(size), "anchor": [3, 1, 3], "cells": cells, "flight": module.get("flight", {})}})
	return {"placements": placements}


func clear(message: String) -> void:
	_placements = []
	_image = null
	_image_view.texture = null
	_description.text = message


func refresh() -> void:
	if _placements.is_empty():
		return
	_image = render(_workspace, _placements, _cutaway.button_pressed, _minimum_y + int(_floor.value) * 7, _resolution)
	_image_view.texture = ImageTexture.create_from_image(_image)
	_description.text = _summary + (" | Cutaway (roof and upper wall layers hidden)" if _cutaway.button_pressed else " | Full voxel geometry")


func export_png(path: String) -> Error:
	return ERR_UNCONFIGURED if _image == null else _image.save_png(path)


# Orthographic software rasterizer for a reproducible Studio export, including
# on headless CI. Reads the actual authored voxel polygons, rotations, UVs and
# textures; it is not an abstract room diagram and never changes gameplay data.
static func render(workspace: String, placements: Array, cutaway: bool, max_y: int, resolution: Vector2i = Vector2i(1280, 900)) -> Image:
	var cells: Dictionary = {}
	var minimum := Vector2(INF, INF)
	var maximum := Vector2(-INF, -INF)
	for placement in placements:
		if placement.origin.y > max_y:
			continue
		for cell in Prefab.placement(placement.prefab, placement.origin, placement.get("turns", 0)):
			var point := Prefab.coordinate(cell.position)
			if cell.voxel == Prefab.AIR:
				continue
			# Cut only the display, never the chunk geometry. The stair
			# flight uses its grade rather than a flat cutting plane.
			if cutaway:
				var surface := int(placement.origin.y) - 1
				var flight: Dictionary = placement.prefab.get("flight", {})
				if not flight.is_empty():
					var direction: Vector2i = flight.direction
					var row: int = 3 + (point.x - placement.origin.x) * direction.x + (point.z - placement.origin.z) * direction.y
					surface += clampi(row + 1 - (7 - int(flight.rise)) / 2, 0, int(flight.rise))
				if point.y - surface >= 3 and (not flight.is_empty() or not placement.prefab.get("id", "").is_empty()):
					continue
			cells[point] = cell
			var projected := _project(Vector3(point))
			minimum = minimum.min(projected - Vector2(2, 2))
			maximum = maximum.max(projected + Vector2(2, 2))
	var image := Image.create_empty(resolution.x, resolution.y, false, Image.FORMAT_RGBA8)
	image.fill(Color("#18232e"))
	if cells.is_empty():
		return image
	var scale := minf((resolution.x - 64.0) / maxf(1, maximum.x - minimum.x), (resolution.y - 64.0) / maxf(1, maximum.y - minimum.y))
	var offset := Vector2(resolution) * 0.5 - (minimum + maximum) * 0.5 * scale
	var depth := PackedFloat32Array()
	depth.resize(resolution.x * resolution.y)
	depth.fill(-INF)
	var cache: Dictionary = {}
	var texture_cache: Dictionary = {}
	for point: Vector3i in cells:
		var cell: Dictionary = cells[point]
		var key := str(cell.voxel) + ":" + str(cell.orientation)
		if not cache.has(key):
			cache[key] = _faces(workspace, cell, texture_cache)
		for face in cache[key]:
			# Cull fully covered cube faces and faces looking away from the camera.
			var neighbor := point + Vector3i(face.normal.round())
			if face.cube and cells.has(neighbor) and cells[neighbor].voxel == cell.voxel:
				continue
			var vertices: Array = face.vertices
			for i in range(1, vertices.size() - 1):
				var triangle: Array = []
				for index in [0, i, i + 1]:
					var p: Vector3 = Vector3(point) + vertices[index].point
					triangle.append({"screen": _project(p) * scale + offset, "depth": p.x + p.y + p.z, "uv": vertices[index].uv})
				_triangle(image, depth, triangle, face.texture, face.shade)
	return image


static func _project(point: Vector3) -> Vector2:
	return Vector2(point.x - point.z, (point.x + point.z) * 0.5 - point.y)


static func _faces(workspace: String, cell: Dictionary, texture_cache: Dictionary) -> Array:
	var result: Array = []
	var loaded: Variant = JsonFile.read(workspace.path_join(cell.voxel)).get("data")
	var resolved := Definition.resolve(workspace, loaded)
	if resolved.has("error"):
		return result
	for polygon in resolved.shape.polygons:
		var vertices: Array = []
		for vertex in polygon.vertices:
			vertices.append({"point": Builder.orient(Shape.vector3(vertex.position), cell.orientation), "uv": Shape.vector2(vertex.uv)})
		var normal: Vector3 = (vertices[1].point - vertices[0].point).cross(vertices[2].point - vertices[0].point).normalized()
		if int(cell.orientation) >= 4:
			normal = -normal
		if normal.dot(Vector3.ONE) <= 0.001:
			continue
		var material: Dictionary = resolved.materials[polygon.slot]
		var texture_key := str(material.texture.id)
		if not texture_cache.has(texture_key):
			texture_cache[texture_key] = TextureAsset.crop(workspace, material.texture)
		result.append({"vertices": vertices, "normal": normal, "cube": resolved.shape.id == "cube",
			"texture": texture_cache[texture_key], "shade": clampf(0.68 + normal.dot(Vector3(0.12, 0.28, 0.02)), 0.4, 1.0)})
	return result


static func _triangle(image: Image, depth: PackedFloat32Array, vertices: Array, texture: Image, shade: float) -> void:
	var a: Vector2 = vertices[0].screen
	var b: Vector2 = vertices[1].screen
	var c: Vector2 = vertices[2].screen
	var determinant := (b - a).cross(c - a)
	if absf(determinant) < 0.0001:
		return
	var minimum := a.min(b).min(c)
	var maximum := a.max(b).max(c)
	var width := image.get_width()
	for y in range(maxi(0, floori(minimum.y)), mini(image.get_height() - 1, ceili(maximum.y)) + 1):
		for x in range(maxi(0, floori(minimum.x)), mini(width - 1, ceili(maximum.x)) + 1):
			var p := Vector2(x + 0.5, y + 0.5)
			var wb := (p - a).cross(c - a) / determinant
			var wc := (b - a).cross(p - a) / determinant
			var wa := 1.0 - wb - wc
			if minf(wa, minf(wb, wc)) < -0.0001:
				continue
			var z: float = wa * vertices[0].depth + wb * vertices[1].depth + wc * vertices[2].depth
			var index := y * width + x
			if z <= depth[index]:
				continue
			var uv: Vector2 = wa * vertices[0].uv + wb * vertices[1].uv + wc * vertices[2].uv
			var color := Color.WHITE if texture == null else texture.get_pixel(clampi(int(uv.x * texture.get_width()), 0, texture.get_width() - 1), clampi(int((1.0 - uv.y) * texture.get_height()), 0, texture.get_height() - 1))
			if color.a < 0.5:
				continue
			depth[index] = z
			image.set_pixel(x, y, Color(color.r * shade, color.g * shade, color.b * shade, 1))
