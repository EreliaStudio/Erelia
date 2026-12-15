extends VBoxContainer

signal export_requested

const Chunk = preload("res://shared/voxel/chunk.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")

const RADIUS := 3
const MAX_PENDING := 4
const MESH_BUDGET := 2

var _view := SubViewportContainer.new()
var _viewport := SubViewport.new()
var _camera := Camera3D.new()
var _models := Node3D.new()
var _info := Label.new()
var _terrain: Terrain
var _overlay: Overlay
var _renderer: Renderer
var _bytes: Dictionary = {}
var _nodes: Dictionary = {}
var _pending: Dictionary = {}
var _dirty: Dictionary = {}
var _wanted: Dictionary = {}
var _center := Vector3i(-1, -1, -1)
var _speed := 24.0
var _dragging := false


func _ready() -> void:
	name = "Visualize"
	var toolbar := HBoxContainer.new()
	add_child(toolbar)
	var reset := Button.new()
	reset.text = "Return to spawn"
	reset.pressed.connect(reset_camera)
	toolbar.add_child(reset)
	var export_button := Button.new()
	export_button.text = "Export isometric PNG"
	export_button.pressed.connect(func() -> void: export_requested.emit())
	toolbar.add_child(export_button)
	_info.size_flags_horizontal = SIZE_EXPAND_FILL
	toolbar.add_child(_info)
	var hint := Label.new()
	hint.text = "Click view · ZQSD / WASD move · Space rise · Ctrl descend · Right drag look · Wheel speed · Shift boost"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(hint)
	_view.size_flags_vertical = SIZE_EXPAND_FILL
	_view.stretch = true
	_view.focus_mode = Control.FOCUS_ALL
	_view.gui_input.connect(_view_input)
	_view.focus_exited.connect(func() -> void: _dragging = false)
	add_child(_view)
	_view.add_child(_viewport)
	_viewport.world_3d = World3D.new()
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#a9c8df")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.65
	_viewport.add_child(environment)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	light.light_energy = 1.0
	_viewport.add_child(light)
	_viewport.add_child(_models)
	_viewport.add_child(_camera)
	_camera.current = true
	_camera.fov = 70
	_camera.near = 0.1
	_camera.far = 5000
	set_process(false)


func show_world(root: String, scenario: Dictionary) -> String:
	clear()
	var renderer := Renderer.new()
	renderer.root = root
	renderer.references = scenario["catalog"]["references"]
	var error := renderer.configure(false)
	if not error.is_empty():
		return error
	_renderer = renderer
	_terrain = scenario["terrain"]
	_overlay = scenario["overlay"]
	reset_camera()
	set_process(true)
	return ""


func reset_camera() -> void:
	if _overlay == null:
		return
	var target := _overlay.spawn + Vector3(0, 3, 0)
	_camera.position = target + Vector3(18, 19, 24)
	_camera.look_at(target)
	_speed = 24.0
	_center = Vector3i(-1, -1, -1)


func clear() -> void:
	set_process(false)
	_dragging = false
	for entry in _pending.values():
		WorkerThreadPool.wait_for_task_completion(entry["task"])
	_pending.clear()
	for node in _nodes.values():
		_models.remove_child(node)
		node.queue_free()
	_nodes.clear()
	_bytes.clear()
	_dirty.clear()
	_wanted.clear()
	_terrain = null
	_overlay = null
	_renderer = null
	_center = Vector3i(-1, -1, -1)


func _exit_tree() -> void:
	clear()


func _view_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed:
			_view.grab_focus()
		match event.button_index:
			MOUSE_BUTTON_RIGHT:
				_dragging = event.pressed
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					_speed = minf(2048.0, _speed * 1.5)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					_speed = maxf(2.0, _speed / 1.5)
	elif event is InputEventMouseMotion and _dragging:
		_camera.rotation.y -= event.relative.x * 0.003
		_camera.rotation.x = clampf(_camera.rotation.x - event.relative.y * 0.003, -PI * 0.49, PI * 0.49)


func _process(delta: float) -> void:
	if _terrain == null or not is_visible_in_tree():
		return
	if _view.has_focus():
		var direction := Vector3.ZERO
		direction.z = float(Input.is_key_pressed(KEY_S)) - float(Input.is_key_pressed(KEY_Z) or Input.is_key_pressed(KEY_W))
		direction.x = float(Input.is_key_pressed(KEY_D)) - float(Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_A))
		direction.y = float(Input.is_key_pressed(KEY_SPACE)) - float(Input.is_key_pressed(KEY_CTRL))
		move_camera(direction, delta, Input.is_key_pressed(KEY_SHIFT))
	var center := Chunk.coordinate(_camera.position)
	if center != _center:
		_center = center
		_update_interest()
	_collect()
	_request()
	_rebuild()
	_info.text = "XYZ %.0f / %.0f / %.0f | %.0f voxels/s | %d/%d chunks" % [_camera.position.x, _camera.position.y, _camera.position.z, _speed, _bytes.size(), _wanted.size()]


func move_camera(direction: Vector3, delta: float, boost: bool = false) -> void:
	if _terrain == null or direction.is_zero_approx():
		return
	var forward := -_camera.global_basis.z
	forward.y = 0
	forward = forward.normalized()
	var right := _camera.global_basis.x
	right.y = 0
	right = right.normalized()
	var movement := right * direction.x - forward * direction.z + Vector3.UP * direction.y
	_camera.position += movement.normalized() * _speed * delta * (4.0 if boost else 1.0)
	var limit := Vector3(_terrain.dimensions)
	_camera.position = _camera.position.clamp(Vector3(-32, -32, -32), limit + Vector3(32, 256, 32))


func _update_interest() -> void:
	_wanted.clear()
	var sample := _terrain.column_sampler(false)
	var maximum := Chunk.coordinate(Vector3(_terrain.dimensions - Vector3i.ONE))
	for z in range(maxi(0, _center.z - RADIUS), mini(maximum.z, _center.z + RADIUS) + 1):
		for x in range(maxi(0, _center.x - RADIUS), mini(maximum.x, _center.x + RADIUS) + 1):
			var gx := mini(x * Chunk.SIDE + 8, _terrain.dimensions.x - 1)
			var gz := mini(z * Chunk.SIDE + 8, _terrain.dimensions.z - 1)
			var natural := int(sample.call(gx, gz)["height"])
			var surface := _overlay.surface_at(gx, gz, natural)
			var altitude := mini(_center.y, floori(float(surface) / Chunk.SIDE))
			for y in range(maxi(0, altitude - 2), mini(maximum.y, altitude + 2) + 1):
				_wanted[Vector3i(x, y, z)] = true
	for coordinate: Vector3i in _terrain.exterior.patches:
		if absi(coordinate.x - _center.x) <= RADIUS and absi(coordinate.z - _center.z) <= RADIUS:
			_wanted[coordinate] = true
	for coordinate in _bytes.keys():
		if not _wanted.has(coordinate):
			_bytes.erase(coordinate)
			_dirty.erase(coordinate)
			if _nodes.has(coordinate):
				var node: Node3D = _nodes[coordinate]
				_models.remove_child(node)
				node.queue_free()
				_nodes.erase(coordinate)
			_mark(coordinate)


func _ordered(points: Array) -> Array:
	var center := _center
	points.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		return Vector3(a - center).length_squared() < Vector3(b - center).length_squared())
	return points


func _request() -> void:
	for coordinate: Vector3i in _ordered(_wanted.keys()):
		if _pending.size() >= MAX_PENDING:
			break
		if _bytes.has(coordinate) or _pending.has(coordinate):
			continue
		var terrain := _terrain
		var patch: Dictionary = _overlay.patches.get(coordinate, {})
		var result: Array = [PackedByteArray()]
		var task := WorkerThreadPool.add_task(func() -> void:
			result[0] = Overlay.apply(terrain.generate(coordinate, Callable(), patch.get("reserved", {})), coordinate, patch))
		_pending[coordinate] = {"task": task, "result": result}


func _collect() -> void:
	for coordinate: Vector3i in _pending.keys():
		var entry: Dictionary = _pending[coordinate]
		if not WorkerThreadPool.is_task_completed(entry["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(entry["task"])
		_pending.erase(coordinate)
		var bytes: PackedByteArray = entry["result"][0]
		if _wanted.has(coordinate) and bytes.size() == Chunk.BYTE_COUNT:
			_bytes[coordinate] = bytes
			_mark(coordinate)


func _mark(coordinate: Vector3i) -> void:
	if _bytes.has(coordinate):
		_dirty[coordinate] = true
	for direction: Vector3i in Geometry.DIRECTIONS:
		if _bytes.has(coordinate + direction):
			_dirty[coordinate + direction] = true


func _rebuild() -> void:
	var count := 0
	for coordinate: Vector3i in _ordered(_dirty.keys()):
		if count >= MESH_BUDGET:
			break
		_dirty.erase(coordinate)
		var neighbors: Dictionary = {}
		for direction: Vector3i in Geometry.DIRECTIONS:
			if _bytes.has(coordinate + direction):
				neighbors[direction] = _bytes[coordinate + direction]
		var node := _renderer.build(coordinate, _bytes[coordinate], neighbors, false)
		if node == null:
			continue
		if _nodes.has(coordinate):
			var old: Node3D = _nodes[coordinate]
			_models.remove_child(old)
			old.queue_free()
		_nodes[coordinate] = node
		_models.add_child(node)
		count += 1
