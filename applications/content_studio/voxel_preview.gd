extends SubViewportContainer

var _viewport := SubViewport.new()
var _model := MeshInstance3D.new()
var _camera := Camera3D.new()
var _yaw := -0.75
var _pitch := 0.65
var _distance := 2.8


func _ready() -> void:
	custom_minimum_size = Vector2(330, 300)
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
	environment.environment.ambient_light_energy = 0.7
	_viewport.add_child(environment)
	_viewport.add_child(_model)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	light.light_energy = 1.0
	_viewport.add_child(light)
	_viewport.add_child(_camera)
	_camera.current = true
	_camera.fov = 48.0
	_update_camera()


func show_mesh(mesh: Mesh) -> void:
	_model.mesh = mesh


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0:
		_yaw -= event.relative.x * 0.01
		_pitch = clampf(_pitch + event.relative.y * 0.01, -1.45, 1.45)
		_update_camera()
		accept_event()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(1.6, _distance - 0.2)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(6.0, _distance + 0.2)
		else:
			return
		_update_camera()
		accept_event()


func _update_camera() -> void:
	_camera.position = _distance * Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	_camera.look_at(Vector3.ZERO)
