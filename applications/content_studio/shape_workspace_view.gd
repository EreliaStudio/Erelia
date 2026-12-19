extends Control

signal face_picked(face_index: int)

const Builder = preload("res://shared/voxel/mesh_builder.gd")
const Document = preload("res://applications/content_studio/shape_workspace_document.gd")

var _surface := SubViewportContainer.new()
var _viewport := SubViewport.new()
var _camera := Camera3D.new()
var _models := Node3D.new()
var _wireframe := MeshInstance3D.new()
var _face_highlights := Node3D.new()
var _vertex_labels := Node3D.new()
var _inset_highlight := MeshInstance3D.new()
var _gizmo := MeshInstance3D.new()
var _hint := Label.new()
var _data: Dictionary = {}
var _selected_face := -1
var _selected_faces: Array[int] = []
var _orientation := 0
var _inset_points: Array[Vector2] = []
var _yaw := 0.75
var _pitch := 0.45
var _distance := 2.6
var _dragging := false
var _press_position := Vector2.ZERO
var _moved := false
var _active := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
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
	world.ambient_light_energy = 0.9
	environment.environment = world
	_viewport.add_child(environment)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-52, -32, 0)
	light.light_energy = 1.15
	_viewport.add_child(light)
	_viewport.add_child(_models)
	_viewport.add_child(_wireframe)
	_viewport.add_child(_face_highlights)
	_viewport.add_child(_vertex_labels)
	_viewport.add_child(_inset_highlight)
	_viewport.add_child(_gizmo)
	_viewport.add_child(_camera)
	_camera.current = true
	_camera.fov = 42.0
	_camera.near = 0.05
	_camera.far = 100.0
	_wireframe.mesh = _unit_wire_mesh()
	_wireframe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_inset_highlight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_gizmo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.position = Vector2(12, 56)
	_hint.add_theme_color_override("font_color", Color(0.93, 0.95, 0.98, 0.9))
	_hint.add_theme_color_override("font_shadow_color", Color(0.02, 0.04, 0.07, 0.95))
	_hint.text = "Click a face to select it · drag to orbit · wheel to zoom"
	add_child(_hint)
	_update_camera()


func set_active(active: bool) -> void:
	_active = active
	if not active:
		_dragging = false


func _unit_wire_mesh() -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(0.45, 0.55, 0.68, 0.55)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, material)
	var half := 0.5
	var corners: Array[Vector3] = []
	for x in [-half, half]:
		for y in [-half, half]:
			for z in [-half, half]:
				corners.append(Vector3(x, y, z))
	for i in range(corners.size()):
		for j in range(i + 1, corners.size()):
			var delta := corners[i] - corners[j]
			var same := 0
			if absf(delta.x) < 0.001:
				same += 1
			if absf(delta.y) < 0.001:
				same += 1
			if absf(delta.z) < 0.001:
				same += 1
			if same == 2:
				mesh.surface_add_vertex(corners[i])
				mesh.surface_add_vertex(corners[j])
	mesh.surface_end()
	return mesh


func show_shape(data: Dictionary, selected_face: int = -1, inset: Dictionary = {}, orientation: int = 0, selected_faces: Array = []) -> void:
	_data = data.duplicate(true)
	_selected_face = selected_face
	_orientation = orientation
	_selected_faces.clear()
	if selected_face >= 0:
		_selected_faces.append(selected_face)
	for face in selected_faces:
		if not _selected_faces.has(int(face)):
			_selected_faces.append(int(face))
	_inset_points.clear()
	for child in _models.get_children():
		_models.remove_child(child)
		child.queue_free()
	if not data.is_empty() and not data.get("polygons", []).is_empty():
		var mesh := Builder.build(data, "", {}, orientation)
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_models.add_child(node)
	_refresh_overlays(inset)


func _refresh_overlays(inset: Dictionary = {}) -> void:
	for child in _face_highlights.get_children():
		_face_highlights.remove_child(child)
		child.queue_free()
	for child in _vertex_labels.get_children():
		_vertex_labels.remove_child(child)
		child.queue_free()
	_inset_highlight.mesh = null
	_gizmo.mesh = null
	if _data.is_empty() or _selected_face < 0 or _orientation != 0:
		return
	var scratch := Document.new()
	scratch.load_data(_data)
	for face_index in _selected_faces:
		var highlight_frame := scratch.face_frame(face_index)
		if highlight_frame.is_empty():
			continue
		var face_points: Array[Vector2] = highlight_frame["points"]
		var face_vertices: Array[Vector3] = []
		for point in face_points:
			face_vertices.append(scratch.face_point(highlight_frame, point) - Vector3(0.5, 0.5, 0.5))
		var highlight_material := _polygon_mesh(face_vertices, highlight_frame["normal"], Color(1.0, 0.82, 0.35, 0.34 if face_index == _selected_face else 0.22))
		if highlight_material != null:
			var highlight_node := MeshInstance3D.new()
			highlight_node.mesh = highlight_material
			highlight_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_face_highlights.add_child(highlight_node)
	var frame := scratch.face_frame(_selected_face)
	if frame.is_empty():
		return
	var face_points: Array[Vector2] = frame["points"]
	var face_vertices: Array[Vector3] = []
	for point in face_points:
		face_vertices.append(scratch.face_point(frame, point) - Vector3(0.5, 0.5, 0.5))
	var normal: Vector3 = frame["normal"]
	_add_vertex_labels(face_points, face_vertices, normal)
	if inset.is_empty() or not inset.has("points"):
		return
	_inset_points = inset["points"]
	var inset_vertices: Array[Vector3] = []
	for point in _inset_points:
		inset_vertices.append(scratch.face_point(frame, point) - Vector3(0.5, 0.5, 0.5))
	_inset_highlight.mesh = _polygon_mesh(inset_vertices, normal, Color(1.0, 0.55, 0.2, 0.62))
	var center := Vector3.ZERO
	for vertex in inset_vertices:
		center += vertex
	center /= float(maxi(1, inset_vertices.size()))
	_gizmo.mesh = _axis_mesh(center + normal * 0.01, center + normal * 0.32, Color("#76dcff"))


func _add_vertex_labels(face_points: Array[Vector2], face_vertices: Array[Vector3], normal: Vector3) -> void:
	var font := ThemeDB.fallback_font
	if font == null:
		return
	for i in range(face_vertices.size()):
		var label := Label3D.new()
		label.text = str(i + 1)
		label.font = font
		label.font_size = 24
		label.pixel_size = 0.005
		label.modulate = Color("#ffe08a")
		label.outline_modulate = Color("#111820")
		label.outline_size = 8
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.position = face_vertices[i] + normal * 0.025
		_vertex_labels.add_child(label)


func _polygon_mesh(vertices: Array[Vector3], normal: Vector3, color: Color) -> ArrayMesh:
	if vertices.size() < 3:
		return null
	var points := PackedVector3Array()
	for vertex in vertices:
		points.append(vertex + normal * 0.002)
	var indices := PackedInt32Array()
	for i in range(1, points.size() - 1):
		indices.append(0)
		indices.append(i)
		indices.append(i + 1)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, material)
	return mesh


func _axis_mesh(start: Vector3, finish: Vector3, color: Color) -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.no_depth_test = true
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, material)
	mesh.surface_add_vertex(start)
	mesh.surface_add_vertex(finish)
	var direction := (finish - start).normalized()
	var side := direction.cross(Vector3.UP)
	if side.length_squared() < 0.001:
		side = direction.cross(Vector3.RIGHT)
	side = side.normalized() * 0.035
	mesh.surface_add_vertex(finish)
	mesh.surface_add_vertex(finish - direction * 0.07 + side)
	mesh.surface_add_vertex(finish)
	mesh.surface_add_vertex(finish - direction * 0.07 - side)
	mesh.surface_end()
	return mesh


func frame_view() -> void:
	_yaw = 0.75
	_pitch = 0.45
	_distance = 2.6
	_update_camera()


func face_on(face_index: int) -> void:
	var scratch := Document.new()
	scratch.load_data(_data)
	var frame := scratch.face_frame(face_index)
	if frame.is_empty():
		return
	var normal: Vector3 = frame["normal"]
	_yaw = atan2(normal.x, normal.z)
	_pitch = asin(clampf(normal.y, -0.99, 0.99))
	_distance = 2.6
	_update_camera()


func _update_camera() -> void:
	var horizontal := cos(_pitch)
	var position := Vector3(sin(_yaw) * horizontal, sin(_pitch), cos(_yaw) * horizontal) * _distance
	_camera.position = position
	if position.length_squared() > 0.0001:
		_camera.look_at(Vector3.ZERO, Vector3.UP)


func _gui_input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT:
			if button.pressed:
				_dragging = true
				_moved = false
				_press_position = button.position
				grab_focus()
			else:
				if _dragging and not _moved:
					var face := pick_face(button.position)
					if face >= 0:
						face_picked.emit(face)
				_dragging = false
			accept_event()
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = clampf(_distance * 0.9, 1.4, 8.0)
			_update_camera()
			accept_event()
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = clampf(_distance * 1.1, 1.4, 8.0)
			_update_camera()
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var motion := event as InputEventMouseMotion
		if motion.position.distance_to(_press_position) > 4.0:
			_moved = true
		if _moved:
			_yaw -= motion.relative.x * 0.01
			_pitch = clampf(_pitch + motion.relative.y * 0.01, -1.45, 1.45)
			_update_camera()
		accept_event()


func pick_face(screen_position: Vector2) -> int:
	if size.x <= 0 or size.y <= 0 or _data.is_empty():
		return -1
	var viewport_point := screen_position * Vector2(_viewport.size) / size
	var origin := _camera.project_ray_origin(viewport_point)
	var direction := _camera.project_ray_normal(viewport_point)
	var scratch := Document.new()
	scratch.load_data(_data)
	var polygons: Array = _data.get("polygons", [])
	var nearest := INF
	var best := -1
	for index in range(polygons.size()):
		var frame := scratch.face_frame(index)
		if frame.is_empty():
			continue
		var normal: Vector3 = frame["normal"]
		var point: Vector3 = frame["origin"]
		var denominator := normal.dot(direction)
		if absf(denominator) < 0.000001:
			continue
		var t := normal.dot(point - origin) / denominator
		if t < 0.0 or t >= nearest:
			continue
		var hit := origin + direction * t
		var delta := hit - point
		var local := Vector2(delta.dot(frame["u"]), delta.dot(frame["v"]))
		var points: Array[Vector2] = frame["points"]
		if Geometry2D.is_point_in_polygon(local, PackedVector2Array(points)):
			nearest = t
			best = index
	return best
