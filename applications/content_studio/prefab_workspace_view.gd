extends Control

signal place_requested(point: Vector3i)
signal erase_requested(point: Vector3i)
signal pick_requested
signal orientation_changed(orientation: int)
signal target_changed(info: Dictionary)
signal hotbar_requested(slot: int)

const Prefab = preload("res://shared/voxel/prefab.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")

const CHUNK_SIZE := 16
const MOVE_SPEED := 8.0
const BOOST_MULTIPLIER := 3.0
const LOOK_SENSITIVITY := 0.0022
const PITCH_LIMIT := 1.48
const DEFAULT_REACH := 8.0
const TARGET_COLOR := Color("#ffe08a")
const AIR_COLOR := Color("#c58cff")
const MARKER_COLOR := Color("#d4a3ff")
const ANCHOR_COLOR := Color("#50d8ff")


class Crosshair extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		resized.connect(queue_redraw)

	func _draw() -> void:
		var center := size * 0.5
		var outline := Color(0.05, 0.08, 0.12, 0.9)
		var line := Color(1.0, 1.0, 1.0, 0.95)
		for offsets in [
			[Vector2(-10, 0), Vector2(-3, 0)],
			[Vector2(3, 0), Vector2(10, 0)],
			[Vector2(0, -10), Vector2(0, -3)],
			[Vector2(0, 3), Vector2(0, 10)],
		]:
			draw_line(center + offsets[0], center + offsets[1], outline, 4.0)
			draw_line(center + offsets[0], center + offsets[1], line, 2.0)
		draw_circle(center, 2.5, outline)
		draw_circle(center, 1.3, line)


var _workspace := ""
var _cells: Dictionary = {}
var _markers: Dictionary = {}
var _anchor := Vector3i.ZERO
var _size := Vector3i.ZERO
var _bounded := false
var _chunk_nodes: Dictionary = {}
var _chunk_cells: Dictionary = {}
var _mesh_cache: Dictionary = {}
var _ghost_cache: Dictionary = {}
var _material_keys: Dictionary = {}
var _active_block := ""
var _orientation := 0
var _reach := DEFAULT_REACH
var _grid_visible := true
var _axes_visible := true
var _target_info: Dictionary = {}
var _last_target_key := ""
var _target_dirty := true
var _active := false
var _interaction_enabled := false
var _mouse_captured := false
var _yaw := 0.0
var _pitch := 0.0
var _speed := MOVE_SPEED

var _surface := SubViewportContainer.new()
var _viewport := SubViewport.new()
var _camera := Camera3D.new()
var _models := Node3D.new()
var _grid_mesh := MeshInstance3D.new()
var _axes_mesh := MeshInstance3D.new()
var _markers_root := Node3D.new()
var _anchor_node := MeshInstance3D.new()
var _target_node := MeshInstance3D.new()
var _ghost_node := MeshInstance3D.new()
var _crosshair := Crosshair.new()
var _hint := Label.new()
var _grid_material: StandardMaterial3D
var _air_material: StandardMaterial3D
var _air_wire_mesh: ImmediateMesh


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_surface.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_surface.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_surface.stretch = true
	_surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_surface)
	_surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_surface.add_child(_viewport)
	_viewport.world_3d = World3D.new()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var environment := WorldEnvironment.new()
	var world := Environment.new()
	world.background_mode = Environment.BG_COLOR
	world.background_color = Color("#172334")
	world.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.ambient_light_color = Color.WHITE
	world.ambient_light_energy = 0.88
	environment.environment = world
	_viewport.add_child(environment)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-52, -32, 0)
	light.light_energy = 1.15
	_viewport.add_child(light)
	_viewport.add_child(_models)
	_viewport.add_child(_grid_mesh)
	_viewport.add_child(_axes_mesh)
	_viewport.add_child(_markers_root)
	_viewport.add_child(_anchor_node)
	_viewport.add_child(_target_node)
	_viewport.add_child(_ghost_node)
	_viewport.add_child(_camera)
	_camera.current = true
	_camera.fov = 70.0
	_camera.near = 0.05
	_camera.far = 2000.0
	_configure_helpers()
	add_child(_crosshair)
	_hint.name = "WorkspaceHint"
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.add_theme_color_override("font_color", Color(0.93, 0.95, 0.98, 0.92))
	_hint.add_theme_color_override("font_shadow_color", Color(0.02, 0.04, 0.07, 0.95))
	_hint.add_theme_constant_override("shadow_offset_x", 1)
	_hint.add_theme_constant_override("shadow_offset_y", 1)
	_hint.text = "Click viewport to capture mouse · WASD/ZQSD fly · Space/Ctrl up/down · R yaw · T flip · Q pick · 1-9 hotbar · Esc release"
	add_child(_hint)
	resized.connect(_on_resized)
	focus_exited.connect(func() -> void: _set_mouse_captured(false))
	_on_resized()
	_update_camera()
	_update_hint()
	_update_target()
	_apply_target_visibility(false)


func _on_resized() -> void:
	if _hint != null:
		_hint.position = Vector2(12, maxf(8, size.y - 84))
		_hint.size = Vector2(maxf(1, size.x - 24), 24)


func _configure_helpers() -> void:
	_grid_material = _unshaded(Color(0.46, 0.56, 0.68, 0.55))
	_grid_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_air_material = _unshaded(AIR_COLOR)
	_air_material.no_depth_test = true
	_air_wire_mesh = _wire_mesh(AIR_COLOR)
	_target_node.mesh = _wire_mesh(TARGET_COLOR)
	_target_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ghost_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_anchor_node.mesh = _wire_mesh(ANCHOR_COLOR)
	_anchor_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_anchor_node.visible = false
	_target_node.visible = false
	_ghost_node.visible = false
	_grid_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_axes_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _unshaded(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	if color.a < 1.0:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return material


func _wire_mesh(color: Color) -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, _unshaded(color))
	for vertex in _box_edge_vertices(Vector3.ZERO, 0.505):
		mesh.surface_add_vertex(vertex)
	mesh.surface_end()
	return mesh


func _box_edge_vertices(center: Vector3, half: float) -> PackedVector3Array:
	var result := PackedVector3Array()
	var corners: Array[Vector3] = []
	for x in [-half, half]:
		for y in [-half, half]:
			for z in [-half, half]:
				corners.append(center + Vector3(x, y, z))
	for i in range(corners.size()):
		for j in range(i + 1, corners.size()):
			var delta := corners[i] - corners[j]
			var differing := 0
			if absf(delta.x) < 0.001:
				differing += 1
			if absf(delta.y) < 0.001:
				differing += 1
			if absf(delta.z) < 0.001:
				differing += 1
			if differing == 2:
				result.append(corners[i])
				result.append(corners[j])
	return result


func open_workspace(path: String) -> void:
	_workspace = path
	_mesh_cache.clear()
	_ghost_cache.clear()
	_material_keys.clear()


func set_active(active: bool) -> void:
	_active = active
	if not active:
		_set_mouse_captured(false)
	_target_dirty = true


func set_input_enabled(enabled: bool) -> void:
	_interaction_enabled = enabled
	if not enabled:
		_set_mouse_captured(false)


func is_input_enabled() -> bool:
	return _interaction_enabled


func is_mouse_captured() -> bool:
	return _mouse_captured


func set_mouse_captured(captured: bool) -> void:
	_set_mouse_captured(captured)


func _set_mouse_captured(captured: bool) -> void:
	var next := captured and _active and _interaction_enabled
	if _mouse_captured == next:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if next else Input.MOUSE_MODE_VISIBLE
		_update_hint()
		return
	_mouse_captured = next
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if next else Input.MOUSE_MODE_VISIBLE
	_update_hint()
	if next:
		grab_focus()
	_target_dirty = true


func release_mouse() -> void:
	_set_mouse_captured(false)


func _update_hint() -> void:
	if _hint == null:
		return
	_hint.visible = not _mouse_captured
	_hint.text = "Click viewport to capture mouse · WASD/ZQSD fly · Space/Ctrl up/down · R yaw · T flip · Q pick · 1-9 hotbar · Esc release"


func set_camera_pose(position: Vector3, target: Vector3) -> void:
	_camera.position = position
	var direction := (target - position).normalized()
	if direction.length_squared() > 0.000001:
		_pitch = clampf(asin(clampf(direction.y, -1.0, 1.0)), -PITCH_LIMIT, PITCH_LIMIT)
		_yaw = atan2(-direction.x, -direction.z)
	_update_camera()
	_target_dirty = true


func set_camera_position(position: Vector3) -> void:
	_camera.position = position
	_update_camera()
	_target_dirty = true


func set_camera_angles(yaw: float, pitch: float) -> void:
	_yaw = yaw
	_pitch = clampf(pitch, -PITCH_LIMIT, PITCH_LIMIT)
	_update_camera()
	_target_dirty = true


func camera_position() -> Vector3:
	return _camera.position


func camera_forward() -> Vector3:
	return -_camera.global_transform.basis.z


func _update_camera() -> void:
	_camera.rotation = Vector3(_pitch, _yaw, 0.0)


func reset_camera() -> void:
	_speed = MOVE_SPEED
	if _bounded and _size.x > 0:
		var center := Vector3(_size) * 0.5
		var radius := maxf(5.0, Vector3(_size).length() * 0.82)
		var direction := Vector3(0.85, 0.62, 1.15).normalized()
		set_camera_pose(center + direction * radius, center)
	else:
		set_camera_pose(Vector3(4.8, 3.6, 8.0), Vector3(0.0, 0.4, 0.0))


func move_camera(direction: Vector3, delta: float, boost: bool = false) -> void:
	if direction.is_zero_approx():
		return
	var forward := -_camera.global_transform.basis.z
	var right := _camera.global_transform.basis.x
	var movement := right * direction.x + forward * direction.z + Vector3.UP * direction.y
	if movement.is_zero_approx():
		return
	var multiplier := BOOST_MULTIPLIER if boost else 1.0
	_camera.position += movement.normalized() * _speed * delta * multiplier
	_target_dirty = true


func set_reach(value: float) -> void:
	_reach = clampf(value, 1.0, 64.0)
	_target_dirty = true


func reach() -> float:
	return _reach


func set_grid_visible(visible_value: bool) -> void:
	_grid_visible = visible_value
	_grid_mesh.visible = _grid_visible


func grid_visible() -> bool:
	return _grid_visible


func set_axes_visible(visible_value: bool) -> void:
	_axes_visible = visible_value
	_axes_mesh.visible = _axes_visible


func axes_visible() -> bool:
	return _axes_visible


func active_block() -> String:
	return _active_block


func set_active_block(reference: String) -> void:
	_active_block = reference
	_target_dirty = true


func orientation() -> int:
	return _orientation


func set_orientation(value: int) -> void:
	var next := clampi(value, 0, 7)
	if _orientation == next:
		_target_dirty = true
		return
	_orientation = next
	_target_dirty = true
	orientation_changed.emit(_orientation)


func rotate_orientation() -> void:
	var yaw := _orientation % 4
	var flip := 4 if _orientation >= 4 else 0
	set_orientation((yaw + 1) % 4 + flip)


func flip_orientation() -> void:
	set_orientation(_orientation ^ 4)


func target_info() -> Dictionary:
	return _target_info


func update_cell(point: Vector3i, cell: Variant) -> void:
	if cell == null:
		_cells.erase(point)
	else:
		_cells[point] = cell
	var chunk := _chunk_coordinate(point)
	if not _chunk_cells.has(chunk):
		_chunk_cells[chunk] = {}
	var chunk_cells: Dictionary = _chunk_cells[chunk]
	if cell == null:
		chunk_cells.erase(point)
	else:
		chunk_cells[point] = cell
	_rebuild_chunk(chunk)
	_target_dirty = true


func load_cells(cells: Dictionary, markers: Dictionary, anchor: Vector3i, size: Vector3i, bounded: bool) -> void:
	_cells = cells.duplicate(true)
	_markers = markers.duplicate(true)
	_anchor = anchor
	_size = size
	_bounded = bounded
	for node in _chunk_nodes.values():
		if node != null:
			_models.remove_child(node)
			node.queue_free()
	_chunk_nodes.clear()
	_chunk_cells.clear()
	for point in _cells:
		var chunk := _chunk_coordinate(point)
		if not _chunk_cells.has(chunk):
			_chunk_cells[chunk] = {}
		_chunk_cells[chunk][point] = _cells[point]
	for chunk in _chunk_cells.keys():
		_rebuild_chunk(chunk)
	_rebuild_markers()
	_rebuild_grid()
	_target_dirty = true


func set_markers(markers: Dictionary, anchor: Vector3i) -> void:
	_markers = markers.duplicate(true)
	_anchor = anchor
	_rebuild_markers()
	_target_dirty = true


func chunk_count() -> int:
	return _chunk_nodes.size()


func chunk_node_count() -> int:
	var total := 0
	for child in _models.get_children():
		if child is MeshInstance3D:
			total += 1
	return total


func _chunk_coordinate(point: Vector3i) -> Vector3i:
	return Vector3i(floori(float(point.x) / CHUNK_SIZE), floori(float(point.y) / CHUNK_SIZE), floori(float(point.z) / CHUNK_SIZE))


func _source_mesh(reference: String, orientation: int) -> ArrayMesh:
	if reference.is_empty() or reference == Prefab.AIR:
		return null
	var key := reference + ":" + str(orientation)
	if _mesh_cache.has(key):
		return _mesh_cache[key]
	if _workspace.is_empty():
		_mesh_cache[key] = null
		return null
	var loaded := JsonFile.read(_workspace.path_join(reference), 0)
	if loaded.has("error"):
		_mesh_cache[key] = null
		return null
	var resolved := Definition.resolve(_workspace, loaded["data"])
	if resolved.has("error"):
		_mesh_cache[key] = null
		return null
	var mesh := Builder.build(resolved["shape"], _workspace, resolved["materials"], orientation)
	_mesh_cache[key] = mesh
	return mesh


func _ghost_mesh(reference: String, orientation: int) -> ArrayMesh:
	if reference.is_empty() or reference == Prefab.AIR:
		return null
	var key := reference + ":" + str(orientation)
	if _ghost_cache.has(key):
		return _ghost_cache[key]
	var source := _source_mesh(reference, orientation)
	if source == null:
		_ghost_cache[key] = null
		return null
	var ghost := source.duplicate() as ArrayMesh
	for surface in range(ghost.get_surface_count()):
		var material := ghost.surface_get_material(surface)
		if material is StandardMaterial3D:
			var copy := material.duplicate() as StandardMaterial3D
			copy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var color := copy.albedo_color
			color.a = 0.48
			copy.albedo_color = color
			copy.rim_enabled = true
			copy.rim = 0.35
			ghost.surface_set_material(surface, copy)
	_ghost_cache[key] = ghost
	return ghost


func _material_key(material: Material) -> String:
	if material == null:
		return "null"
	var cache_key := material.get_instance_id()
	if _material_keys.has(cache_key):
		return _material_keys[cache_key]
	var key := "mat"
	if material is StandardMaterial3D:
		var standard := material as StandardMaterial3D
		key = str(standard.albedo_color.to_rgba32()) + ":" + str(standard.transparency) + ":" + str(standard.shading_mode)
		if standard.albedo_texture != null:
			var image := standard.albedo_texture.get_image()
			if image != null:
				key += ":" + str(hash(image.get_data()))
	_material_keys[cache_key] = key
	return key


func _rebuild_chunk(chunk: Vector3i) -> void:
	var chunk_cells: Dictionary = _chunk_cells.get(chunk, {})
	if chunk_cells.is_empty():
		if _chunk_nodes.has(chunk):
			var old: MeshInstance3D = _chunk_nodes[chunk]
			if old != null:
				_models.remove_child(old)
				old.queue_free()
			_chunk_nodes.erase(chunk)
		return
	var groups: Dictionary = {}
	var air_vertices := PackedVector3Array()
	for point: Vector3i in chunk_cells:
		var cell: Dictionary = chunk_cells[point]
		var reference := str(cell.get("voxel", ""))
		var orientation := int(cell.get("orientation", 0))
		if reference == Prefab.AIR:
			air_vertices.append_array(_box_edge_vertices(Vector3(point) + Vector3(0.5, 0.5, 0.5), 0.505))
			continue
		var source := _source_mesh(reference, orientation)
		if source == null:
			continue
		var offset := Vector3(point) + Vector3(0.5, 0.5, 0.5)
		for surface in range(source.get_surface_count()):
			var material := source.surface_get_material(surface)
			var key := _material_key(material)
			if not groups.has(key):
				groups[key] = {
					"material": material,
					"vertices": PackedVector3Array(),
					"normals": PackedVector3Array(),
					"uvs": PackedVector2Array(),
					"indices": PackedInt32Array(),
				}
			var group: Dictionary = groups[key]
			var raw: Array = source.surface_get_arrays(surface)
			var raw_vertices: Variant = raw[Mesh.ARRAY_VERTEX]
			if raw_vertices == null:
				continue
			var vertices: PackedVector3Array = raw_vertices
			var normals := PackedVector3Array()
			if raw[Mesh.ARRAY_NORMAL] != null:
				normals = raw[Mesh.ARRAY_NORMAL]
			var uvs := PackedVector2Array()
			if raw[Mesh.ARRAY_TEX_UV] != null:
				uvs = raw[Mesh.ARRAY_TEX_UV]
			var indices := PackedInt32Array()
			if raw[Mesh.ARRAY_INDEX] != null:
				indices = raw[Mesh.ARRAY_INDEX]
			var base := (group["vertices"] as PackedVector3Array).size()
			var out_vertices: PackedVector3Array = group["vertices"]
			var out_normals: PackedVector3Array = group["normals"]
			var out_uvs: PackedVector2Array = group["uvs"]
			var out_indices: PackedInt32Array = group["indices"]
			for i in range(vertices.size()):
				out_vertices.append(vertices[i] + offset)
				out_normals.append(normals[i] if i < normals.size() else Vector3.UP)
				out_uvs.append(uvs[i] if i < uvs.size() else Vector2.ZERO)
			if indices.is_empty():
				for i in range(vertices.size()):
					out_indices.append(base + i)
			else:
				for index in indices:
					out_indices.append(base + index)
			group["vertices"] = out_vertices
			group["normals"] = out_normals
			group["uvs"] = out_uvs
			group["indices"] = out_indices
	var mesh := ArrayMesh.new()
	for key in groups:
		var group: Dictionary = groups[key]
		var out_vertices: PackedVector3Array = group["vertices"]
		if out_vertices.is_empty():
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = out_vertices
		arrays[Mesh.ARRAY_NORMAL] = group["normals"]
		arrays[Mesh.ARRAY_TEX_UV] = group["uvs"]
		arrays[Mesh.ARRAY_INDEX] = group["indices"]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var surface := mesh.get_surface_count() - 1
		mesh.surface_set_material(surface, group["material"])
	if not air_vertices.is_empty():
		var line_arrays: Array = []
		line_arrays.resize(Mesh.ARRAY_MAX)
		line_arrays[Mesh.ARRAY_VERTEX] = air_vertices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, line_arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _air_material)
	var node: MeshInstance3D
	if _chunk_nodes.has(chunk):
		node = _chunk_nodes[chunk]
	else:
		node = MeshInstance3D.new()
		node.name = "Chunk_%d_%d_%d" % [chunk.x, chunk.y, chunk.z]
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_models.add_child(node)
		_chunk_nodes[chunk] = node
	node.mesh = mesh


func _rebuild_markers() -> void:
	for child in _markers_root.get_children():
		_markers_root.remove_child(child)
		child.queue_free()
	for id in _markers:
		var value: Variant = _markers[id]
		if not value is Array or value.size() != 3:
			continue
		var point := Vector3i(int(value[0]), int(value[1]), int(value[2]))
		var pin := MeshInstance3D.new()
		pin.mesh = _wire_mesh(MARKER_COLOR)
		pin.position = Vector3(point) + Vector3(0.5, 0.5, 0.5)
		pin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_markers_root.add_child(pin)
		var label := Label3D.new()
		label.text = str(id)
		label.modulate = MARKER_COLOR
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.font_size = 34
		label.pixel_size = 0.01
		label.position = Vector3(point) + Vector3(0.5, 1.35, 0.5)
		_markers_root.add_child(label)
	if _bounded:
		_anchor_node.position = Vector3(_anchor) + Vector3(0.5, 0.5, 0.5)
		_anchor_node.visible = true
	else:
		_anchor_node.visible = false


func _rebuild_grid() -> void:
	var lines := ImmediateMesh.new()
	lines.surface_begin(Mesh.PRIMITIVE_LINES, _grid_material)
	var min_x := -16
	var max_x := 16
	var min_z := -16
	var max_z := 16
	if _bounded and _size.x > 0:
		min_x = -8
		min_z = -8
		max_x = maxi(8, _size.x) + 8
		max_z = maxi(8, _size.z) + 8
	for x in range(min_x, max_x + 1):
		lines.surface_add_vertex(Vector3(float(x), 0.002, float(min_z)))
		lines.surface_add_vertex(Vector3(float(x), 0.002, float(max_z)))
	for z in range(min_z, max_z + 1):
		lines.surface_add_vertex(Vector3(float(min_x), 0.002, float(z)))
		lines.surface_add_vertex(Vector3(float(max_x), 0.002, float(z)))
	lines.surface_end()
	_grid_mesh.mesh = lines
	_grid_mesh.visible = _grid_visible
	var axes := ImmediateMesh.new()
	var axis_length := 6.0
	for definition in [
		[Color("#ff6565"), Vector3(axis_length, 0, 0)],
		[Color("#65e08a"), Vector3(0, axis_length, 0)],
		[Color("#65a8ff"), Vector3(0, 0, axis_length)],
	]:
		axes.surface_begin(Mesh.PRIMITIVE_LINES, _unshaded(definition[0]))
		axes.surface_add_vertex(Vector3.ZERO)
		axes.surface_add_vertex(definition[1])
		axes.surface_end()
	_axes_mesh.mesh = axes
	_axes_mesh.visible = _axes_visible


func _input(event: InputEvent) -> void:
	if not _active or not _interaction_enabled:
		return
	if event is InputEventMouseMotion and _mouse_captured:
		var motion := event as InputEventMouseMotion
		_yaw -= motion.relative.x * LOOK_SENSITIVITY
		_pitch = clampf(_pitch - motion.relative.y * LOOK_SENSITIVITY, -PITCH_LIMIT, PITCH_LIMIT)
		_update_camera()
		_target_dirty = true
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if key.keycode == KEY_ESCAPE and _mouse_captured:
			release_mouse()
			get_viewport().set_input_as_handled()
			return
		if not _mouse_captured:
			return
		match key.keycode:
			KEY_R:
				rotate_orientation()
				get_viewport().set_input_as_handled()
			KEY_T:
				flip_orientation()
				get_viewport().set_input_as_handled()
			KEY_Q:
				pick_requested.emit()
				get_viewport().set_input_as_handled()
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
				hotbar_requested.emit(int(key.keycode) - int(KEY_1))
				get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and _mouse_captured:
		var button := event as InputEventMouseButton
		if not button.pressed:
			return
		if button.button_index == MOUSE_BUTTON_LEFT:
			place_at_target()
			get_viewport().set_input_as_handled()
		elif button.button_index == MOUSE_BUTTON_RIGHT:
			erase_at_target()
			get_viewport().set_input_as_handled()


func _gui_input(event: InputEvent) -> void:
	if not _active or not _interaction_enabled:
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.pressed and not _mouse_captured:
			_set_mouse_captured(true)
			accept_event()


func _process(delta: float) -> void:
	if not _active or not _interaction_enabled:
		return
	if _mouse_captured:
		var direction := Vector3.ZERO
		var horizontal := float(Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT))
		var vertical := float(Input.is_key_pressed(KEY_SPACE)) - float(Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_C))
		var forward := float(Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_Z) or Input.is_key_pressed(KEY_UP)) - float(Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN))
		direction = Vector3(horizontal, vertical, forward)
		if not direction.is_zero_approx():
			move_camera(direction, delta, Input.is_key_pressed(KEY_SHIFT))
	if _target_dirty:
		_update_target()


func _update_target() -> void:
	_target_dirty = false
	if not _active and not _bounded and _cells.is_empty():
		return
	var origin := _camera.global_position
	var direction := -_camera.global_transform.basis.z
	var target := _raycast(origin, direction, _reach)
	_target_info = target
	var key := ""
	if target.get("hit", false):
		key = "%s|%s|%s|%s|%s" % [target["plane"], target["cell"], target["normal"], target["placement"], target["voxel"]]
	else:
		key = "none"
	if key != _last_target_key:
		_last_target_key = key
		_apply_target_visibility(target.get("hit", false))
		target_changed.emit(target)
	else:
		_apply_target_visibility(target.get("hit", false))


func _apply_target_visibility(has_target: bool) -> void:
	if not has_target or _target_info.is_empty():
		_target_node.visible = false
		_ghost_node.visible = false
		return
	var cell: Vector3i = _target_info["cell"]
	var placement: Vector3i = _target_info["placement"]
	_target_node.position = Vector3(cell) + Vector3(0.5, 0.5, 0.5)
	_target_node.visible = true
	_ghost_node.position = Vector3(placement) + Vector3(0.5, 0.5, 0.5)
	if _active_block == Prefab.AIR:
		_ghost_node.mesh = _air_wire_mesh
		_ghost_node.visible = true
		return
	var ghost := _ghost_mesh(_active_block, _orientation)
	if ghost == null:
		_ghost_node.visible = false
	else:
		_ghost_node.mesh = ghost
		_ghost_node.visible = true


func _raycast(origin: Vector3, direction: Vector3, max_reach: float) -> Dictionary:
	var best_distance := max_reach + 0.001
	var best_cell := Vector3i.ZERO
	var best_normal := Vector3i.ZERO
	var found := false
	for point: Vector3i in _cells:
		var cell: Dictionary = _cells[point]
		if str(cell.get("voxel", "")) == Prefab.AIR:
			continue
		var hit := _ray_box(origin, direction, point, best_distance)
		if hit.is_empty():
			continue
		var distance := float(hit["distance"])
		if distance < best_distance:
			best_distance = distance
			best_cell = point
			best_normal = hit["normal"]
			found = true
	if found:
		var hit_cell: Dictionary = _cells.get(best_cell, {})
		return {
			"hit": true,
			"plane": false,
			"cell": best_cell,
			"normal": best_normal,
			"placement": best_cell + best_normal,
			"voxel": str(hit_cell.get("voxel", "")),
			"orientation": int(hit_cell.get("orientation", 0)),
		}
	if absf(direction.y) > 0.000001:
		var t := (0.0 - origin.y) / direction.y
		if t >= 0.0 and t <= max_reach:
			var point_hit := origin + direction * t
			var plane_cell := Vector3i(floori(point_hit.x), 0 if origin.y >= 0.0 else -1, floori(point_hit.z))
			return {
				"hit": true,
				"plane": true,
				"cell": plane_cell,
				"normal": Vector3i.UP if origin.y >= 0.0 else Vector3i.DOWN,
				"placement": plane_cell,
				"voxel": "",
				"orientation": 0,
			}
	return {
		"hit": false,
		"plane": false,
		"cell": Vector3i.ZERO,
		"normal": Vector3i.ZERO,
		"placement": Vector3i.ZERO,
		"voxel": "",
		"orientation": 0,
	}


func _ray_box(origin: Vector3, direction: Vector3, cell: Vector3i, max_distance: float) -> Dictionary:
	var tmin := 0.0
	var tmax := max_distance
	var axis := -1
	var normal_sign := 0
	for a in range(3):
		var o := origin[a]
		var d := direction[a]
		var low := float(cell[a])
		var high := low + 1.0
		if absf(d) < 0.000001:
			if o < low or o > high:
				return {}
			continue
		var inv := 1.0 / d
		var t1 := (low - o) * inv
		var t2 := (high - o) * inv
		var sign := -1
		if t1 > t2:
			var swap := t1
			t1 = t2
			t2 = swap
			sign = 1
		if t1 > tmin:
			tmin = t1
			axis = a
			normal_sign = sign
		if t2 < tmax:
			tmax = t2
		if tmin > tmax:
			return {}
	if axis < 0 or tmin < 0.0 or tmin > max_distance:
		return {}
	var normal := Vector3i.ZERO
	normal[axis] = normal_sign
	return {"distance": tmin, "normal": normal}


func place_at_target() -> bool:
	_update_target()
	if not _target_info.get("hit", false):
		return false
	place_requested.emit(_target_info["placement"])
	return true


func erase_at_target() -> bool:
	_update_target()
	if not _target_info.get("hit", false) or _target_info.get("plane", false):
		return false
	erase_requested.emit(_target_info["cell"])
	return true


func pick_at_target() -> bool:
	_update_target()
	if not _target_info.get("hit", false) or _target_info.get("plane", false):
		return false
	pick_requested.emit()
	return true
