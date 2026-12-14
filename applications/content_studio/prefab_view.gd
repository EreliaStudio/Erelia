extends SubViewportContainer

signal cell_requested(point: Vector3i, erase: bool)
signal anchor_requested(point: Vector3i)
signal hovered(point: Vector3i)
const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")

var _viewport := SubViewport.new()
var _camera := Camera3D.new()
var _models := Node3D.new()
var _grid := MeshInstance3D.new()
var _cursor := MeshInstance3D.new()
var _anchor_marker := MeshInstance3D.new()
var _markers := Node3D.new()
var _cache: Dictionary = {}
var _instances: Dictionary = {}
var _air_cells: Dictionary = {}
var anchor_mode := false
var _workspace := ""
var _size := Vector3i(8, 8, 8)
var _layer := 0
var _turns := 0
var _anchor := Vector3i.ZERO
var _yaw := -0.75
var _pitch := 0.60
var _distance := 14.0
const GRID_LINES := 96
var _target := Vector3.ZERO
var _hover := Vector3i(-1, -1, -1)


func _ready() -> void:
	custom_minimum_size = Vector2(390, 350)
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	stretch = true
	add_child(_viewport)
	_viewport.world_3d = World3D.new()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#28313d")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.75
	_viewport.add_child(environment)
	_viewport.add_child(_models)
	_viewport.add_child(_grid)
	_viewport.add_child(_cursor)
	_viewport.add_child(_anchor_marker)
	_viewport.add_child(_markers)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	_viewport.add_child(light)
	_viewport.add_child(_camera)
	_camera.current = true
	_camera.fov = 48.0
	_cursor.mesh = _wire_box(Color("#ffe08a"))
	_anchor_marker.mesh = _wire_box(Color("#50d8ff"))
	var anchor_material := _anchor_marker.mesh.surface_get_material(0) as StandardMaterial3D
	anchor_material.no_depth_test = true
	_cursor.visible = false
	_update_camera()
	mouse_exited.connect(func() -> void: _cursor.visible = false)


func open_workspace(path: String) -> void:
	_workspace = path
	_cache.clear()
	_clear_instances()


func _clear_instances() -> void:
	for node in _instances.values():
		_models.remove_child(node)
		node.queue_free()
	_instances.clear()
	_air_cells.clear()


func _mesh(reference: String, orientation: int) -> Mesh:
	if reference == Prefab.AIR:
		if not _cache.has(Prefab.AIR):
			_cache[Prefab.AIR] = _wire_box(Color("#c58cff"))
		return _cache[Prefab.AIR]
	var key := reference + ":" + str(orientation)
	if not _cache.has(key):
		var loaded := JsonFile.read(_workspace.path_join(reference))
		if loaded.has("error"):
			return null
		var resolved := Definition.resolve(_workspace, loaded["data"])
		if resolved.has("error"):
			return null
		_cache[key] = Builder.build(resolved["shape"], _workspace, resolved["materials"], orientation)
	return _cache[key]


func display(data: Dictionary, layer: int, turns: int, hide_upper: bool = false) -> void:
	var old_size := _size
	_size = Prefab.coordinate(data["size"])
	_anchor = Prefab.coordinate(data["anchor"])
	_layer = layer
	_turns = turns
	# Preview around the anchor; edit coordinates remain local and unrotated.
	var wanted: Dictionary = {}
	_air_cells.clear()
	for cell in Prefab.placement(data, _anchor, turns):
		var position := Prefab.coordinate(cell["position"])
		if not hide_upper or position.y <= layer:
			wanted[position] = cell
			if cell["voxel"] == Prefab.AIR:
				_air_cells[position] = true
	for position in _instances.keys():
		if not wanted.has(position):
			var node: MeshInstance3D = _instances[position]
			_models.remove_child(node)
			node.queue_free()
			_instances.erase(position)
	for position in wanted:
		var cell: Dictionary = wanted[position]
		var mesh := _mesh(cell["voxel"], int(cell["orientation"]))
		if mesh == null:
			continue
		var node: MeshInstance3D
		if _instances.has(position):
			node = _instances[position]
		else:
			node = MeshInstance3D.new()
			_models.add_child(node)
			_instances[position] = node
		node.mesh = mesh
		node.position = Vector3(position) + Vector3(0.5, 0.5, 0.5)
	_anchor_marker.position = Vector3(_anchor) + Vector3(0.5, 0.5, 0.5)
	_show_markers(data, layer, turns, hide_upper)
	_cursor.visible = false
	if old_size != _size or turns != 0:
		frame()
	else:
		_redraw_grid()


func _show_markers(data: Dictionary, layer: int, turns: int, hide_upper: bool) -> void:
	for node in _markers.get_children():
		_markers.remove_child(node)
		node.queue_free()
	for id in data.get("markers", {}):
		var point := _anchor + Prefab.rotate(Prefab.coordinate(data["markers"][id]) - _anchor, turns)
		if hide_upper and point.y > layer:
			continue
		var label := Label3D.new()
		label.text = id
		label.modulate = Color("#d4a3ff")
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.font_size = 30
		label.pixel_size = 0.012
		label.position = Vector3(point) + Vector3(0.5, 1.0, 0.5)
		_markers.add_child(label)
		var pin := MeshInstance3D.new()
		pin.mesh = _wire_box(Color("#d4a3ff"))
		pin.position = Vector3(point) + Vector3(0.5, 0.5, 0.5)
		_markers.add_child(pin)


func frame() -> void:
	var center := Vector3(_size) * 0.5
	var pivot := Vector3(_anchor) + Vector3(0.5, 0.5, 0.5)
	var offset := center - pivot
	for i in range(posmod(_turns, 4)):
		offset = Vector3(offset.z, offset.y, -offset.x)
	_target = pivot + offset
	_distance = maxf(4.0, Vector3(_size).length() * 1.15)
	_update_camera()


func _grid_point(point: Vector3) -> Vector3:
	var pivot := Vector3(_anchor) + Vector3(0.5, 0, 0.5)
	var offset := point - pivot
	for i in range(posmod(_turns, 4)):
		offset = Vector3(offset.z, offset.y, -offset.x)
	return pivot + offset


func _redraw_grid() -> void:
	var lines := ImmediateMesh.new()
	lines.surface_begin(Mesh.PRIMITIVE_LINES, _line_material(Color("#75889c")))
	var pivot := Vector3(_anchor) + Vector3(0.5, 0, 0.5)
	var local_center := _target - pivot
	for i in range(posmod(-_turns, 4)):
		local_center = Vector3(local_center.z, local_center.y, -local_center.x)
	local_center += pivot
	# Draw a bounded patch around the camera target. Coarsen only at a distance.
	var radius := maxf(4.0, _distance * 1.5)
	var step := maxi(1, ceili(radius * 2.0 / GRID_LINES))
	var x0 := maxi(0, floori((local_center.x - radius) / step) * step)
	var z0 := maxi(0, floori((local_center.z - radius) / step) * step)
	var x1 := mini(_size.x, ceili((local_center.x + radius) / step) * step)
	var z1 := mini(_size.z, ceili((local_center.z + radius) / step) * step)
	# Bound grid work independently of prefab dimensions.
	for x in range(x0, x1 + 1, step):
		lines.surface_add_vertex(_grid_point(Vector3(x, _layer + 0.004, z0)))
		lines.surface_add_vertex(_grid_point(Vector3(x, _layer + 0.004, z1)))
	for z in range(z0, z1 + 1, step):
		lines.surface_add_vertex(_grid_point(Vector3(x0, _layer + 0.004, z)))
		lines.surface_add_vertex(_grid_point(Vector3(x1, _layer + 0.004, z)))
	lines.surface_end()
	_grid.mesh = lines


func _line_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	return material


func _wire_box(color: Color) -> ImmediateMesh:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material(color))
	for axis in range(3):
		for a in [-0.505, 0.505]:
			for b in [-0.505, 0.505]:
				var start := Vector3.ZERO
				start[axis] = -0.505
				start[(axis + 1) % 3] = a
				start[(axis + 2) % 3] = b
				var finish := start
				finish[axis] = 0.505
				mesh.surface_add_vertex(start)
				mesh.surface_add_vertex(finish)
	mesh.surface_end()
	return mesh


func pick_ray(origin: Vector3, direction: Vector3) -> Vector3i:
	if _turns != 0 or absf(direction.y) < 0.00001:
		return Vector3i(-1, -1, -1)
	var distance := (float(_layer) - origin.y) / direction.y
	if distance < 0:
		return Vector3i(-1, -1, -1)
	var hit := origin + direction * distance
	var point := Vector3i(floori(hit.x), _layer, floori(hit.z))
	return point if Prefab.in_bounds(point, _size) else Vector3i(-1, -1, -1)


# Select the nearest occupied cell volume, independent of the construction layer.
func pick_anchor_ray(origin: Vector3, direction: Vector3) -> Vector3i:
	var nearest := INF
	var result := Vector3i(-1, -1, -1)
	if _turns != 0:
		return result
	for point in _instances:
		if _air_cells.has(point):
			continue
		var bounds := AABB(Vector3(point), Vector3.ONE)
		var hit: Variant = bounds.intersects_ray(origin, direction)
		if hit != null:
			var distance := origin.distance_squared_to(hit)
			if distance < nearest:
				nearest = distance
				result = point
	return result


func _pick(screen: Vector2, anchor: bool = false) -> Vector3i:
	if size.x <= 0 or size.y <= 0:
		return Vector3i(-1, -1, -1)
	var viewport_point := screen * Vector2(_viewport.size) / size
	var origin := _camera.project_ray_origin(viewport_point)
	var direction := _camera.project_ray_normal(viewport_point)
	return pick_anchor_ray(origin, direction) if anchor else pick_ray(origin, direction)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		if event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
			if event.shift_pressed:
				var right := _camera.transform.basis.x
				var up := _camera.transform.basis.y
				_target += (-right * event.relative.x + up * event.relative.y) * (_distance / maxf(size.y, 1.0))
			else:
				_yaw -= event.relative.x * 0.01
				_pitch = clampf(_pitch + event.relative.y * 0.01, 0.15, 1.52)
			_update_camera()
			_cursor.visible = false
			accept_event()
			return
		_hover = _pick(event.position, anchor_mode)
		_cursor.visible = Prefab.in_bounds(_hover, _size)
		if _cursor.visible:
			_cursor.position = Vector3(_hover) + Vector3(0.5, 0.5, 0.5)
		hovered.emit(_hover)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(2.0, _distance * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(maxf(120.0, Vector3(_size).length() * 4.0), _distance * 1.1)
		elif event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			if anchor_mode or (event.ctrl_pressed and event.button_index == MOUSE_BUTTON_LEFT):
				if event.button_index == MOUSE_BUTTON_LEFT:
					anchor_requested.emit(_pick(event.position, true))
			else:
				var point := _pick(event.position)
				if Prefab.in_bounds(point, _size):
					cell_requested.emit(point, event.button_index == MOUSE_BUTTON_RIGHT)
			accept_event()
			return
		else:
			return
		_update_camera()
		accept_event()


func _update_camera() -> void:
	_camera.position = _target + _distance * Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	_camera.far = maxf(4000.0, _distance + Vector3(_size).length() * 4.0)
	_camera.look_at(_target)
	_redraw_grid()
