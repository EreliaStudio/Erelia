extends VBoxContainer

const Chunk = preload("res://shared/voxel/chunk.gd")
const ContentRoot = preload("res://shared/content_root.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Connection = preload("res://applications/client/connection.gd")

var _connection: Connection
var _catalog: Dictionary = {}
var _renderer := Renderer.new()
var _world_id := ""
var _identity := ""
var _ready_to_move := false
var _chunks: Dictionary = {}
var _avatars: Dictionary = {}
var _targets: Dictionary = {}
var _position := Vector3.ZERO
var _clock := 0.0
var _jump_pending := false
var _last_direction := Vector2.ZERO
var _chunk_bytes: Dictionary = {}
var _yaw := 0.75
var _pitch := 0.42
var _distance := 7.0

var _viewport := SubViewport.new()
var _view := SubViewportContainer.new()
var _scene := Node3D.new()
var _camera := Camera3D.new()
var _status := Label.new()


func configure(connection: Connection) -> void:
	_connection = connection


func _ready() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	_catalog = Chunk.catalog(ContentRoot.installed())
	_renderer.root = ContentRoot.installed()
	_renderer.references = _catalog.get("references", [])
	_view.size_flags_horizontal = SIZE_EXPAND_FILL
	_view.size_flags_vertical = SIZE_EXPAND_FILL
	_view.stretch = true
	_view.focus_mode = Control.FOCUS_ALL
	_view.custom_minimum_size = Vector2(260, 200)
	add_child(_view)
	_view.add_child(_viewport)
	_viewport.world_3d = World3D.new()
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_viewport.add_child(_scene)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#99bad6")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color("#e0e9fa")
	environment.environment.ambient_light_energy = 0.7
	_scene.add_child(environment)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	light.light_energy = 1.15
	_scene.add_child(light)
	_scene.add_child(_camera)
	_camera.current = true
	_camera.fov = 70
	_camera.far = 150
	_view.gui_input.connect(_camera_input)
	var controls := Label.new()
	controls.text = "Click view · ZQSD / WASD · Space: jump · MMB: orbit · Wheel: zoom"
	controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(controls)
	_status.text = "Waiting for world"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_status)


func enter(identity: String) -> String:
	_identity = identity
	if _catalog.has("error"):
		show_error(str(_catalog["error"]))
		return ""
	return _connection.send_request("exploration.enter", {"revision": _catalog["revision"]})


func show_error(message: String) -> void:
	_ready_to_move = false
	_status.text = "Exploration unavailable: " + message


func change_world(id: String) -> void:
	_world_id = id
	_ready_to_move = false
	_jump_pending = false
	for node in _chunks.values():
		_scene.remove_child(node)
		node.queue_free()
	for node in _avatars.values():
		_scene.remove_child(node)
		node.queue_free()
	_chunks.clear()
	_chunk_bytes.clear()
	_last_direction = Vector2.ZERO
	_avatars.clear()
	_targets.clear()
	_status.text = "Loading world " + id


func _vector(value: Variant) -> bool:
	if not value is Array or value.size() != 3:
		return false
	for component in value:
		if not (component is int or component is float) or not is_finite(float(component)):
			return false
	return true


func apply_event(event: String, data: Dictionary) -> void:
	if event == "exploration.error":
		show_error(str(data.get("message", "Unknown error")))
		return
	if data.get("world_id") != _world_id:
		return
	match event:
		"exploration.reset":
			if not _vector(data.get("position")):
				return
			change_world(_world_id)
			_position = Vector3(data["position"][0], data["position"][1], data["position"][2])
		"exploration.chunk":
			if not _vector(data.get("coordinate")) or not data.get("cells") is String:
				return
			var coordinate := Chunk.point(data["coordinate"])
			if _chunks.has(coordinate):
				return
			var bytes := Chunk.decode(data["cells"], _renderer.references.size())
			if bytes.is_empty():
				show_error("Invalid chunk payload.")
				return
			var node := _renderer.build(coordinate, bytes)
			if node == null:
				show_error("Missing visual asset.")
				return
			_scene.add_child(node)
			_chunks[coordinate] = node
			_chunk_bytes[coordinate] = bytes
		"exploration.unload":
			if not _vector(data.get("coordinate")):
				return
			var coordinate := Chunk.point(data["coordinate"])
			if _chunks.has(coordinate):
				var node: Node3D = _chunks[coordinate]
				_scene.remove_child(node)
				node.queue_free()
				_chunks.erase(coordinate)
				_chunk_bytes.erase(coordinate)
		"exploration.players":
			if not _vector(data.get("position")) or not data.get("ready") is bool or not data.get("players") is Array:
				return
			_position = Vector3(data["position"][0], data["position"][1], data["position"][2])
			_ready_to_move = data["ready"]
			var wanted: Dictionary = {}
			if _ready_to_move:
				wanted[_identity] = _position
			for player in data["players"]:
				if player is Dictionary and player.get("name") is String and _vector(player.get("position")):
					wanted[player["name"]] = Vector3(player["position"][0], player["position"][1], player["position"][2])
			for name_key in _avatars.keys():
				if not wanted.has(name_key):
					var node: Node3D = _avatars[name_key]
					_scene.remove_child(node)
					node.queue_free()
					_avatars.erase(name_key)
			for name_key in wanted:
				if not _avatars.has(name_key):
					_avatars[name_key] = _avatar(name_key, wanted[name_key])
			_targets = wanted
			_status.text = "%s | %d chunks | %d other players | %.1f, %.1f, %.1f" % [_world_id, _chunks.size(),
				maxi(0, _avatars.size() - int(_ready_to_move)), _position.x, _position.y, _position.z]


func _avatar(label: String, at: Vector3) -> Node3D:
	var node := Node3D.new()
	_scene.add_child(node)
	node.position = at
	var mesh := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.26
	capsule.height = 1.8
	mesh.mesh = capsule
	mesh.position.y = 0.9
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#4597dd") if label == _identity else Color("#f0a74a")
	mesh.material_override = material
	node.add_child(mesh)
	var tag := Label3D.new()
	tag.text = "You" if label == _identity else label
	tag.position.y = 2.15
	tag.font_size = 32
	tag.pixel_size = 0.006
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	node.add_child(tag)
	return node


func _camera_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_view.grab_focus()
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(2.5, _distance - 0.6)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(18.0, _distance + 0.6)
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
		_yaw -= event.relative.x * 0.01
		_pitch = clampf(_pitch + event.relative.y * 0.01, 0.15, 1.4)
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_SPACE:
		_jump_pending = true
		_view.accept_event()


func _process(delta: float) -> void:
	for name_key in _avatars:
		var node: Node3D = _avatars[name_key]
		node.position = node.position.lerp(_targets[name_key], minf(delta * 12.0, 1.0))
	var target := _position + Vector3(0, 1.1, 0)
	if _avatars.has(_identity):
		target = _avatars[_identity].position + Vector3(0, 1.1, 0)
	_camera.position = target + _distance * Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	_camera.look_at(target)
	if not _ready_to_move or _connection == null:
		return
	_clock += delta
	if _clock < 0.1:
		return
	_clock = 0.0
	var direction := Vector2.ZERO
	if is_visible_in_tree() and _view.has_focus():
		var forward := Vector2(-sin(_yaw), -cos(_yaw))
		var right := Vector2(cos(_yaw), -sin(_yaw))
		var f := int(Input.is_key_pressed(KEY_Z) or Input.is_key_pressed(KEY_W)) - int(Input.is_key_pressed(KEY_S))
		var r := int(Input.is_key_pressed(KEY_D)) - int(Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_A))
		direction = (forward * f + right * r).limit_length(1.0)
	var jumping := _jump_pending and _view.has_focus()
	if direction != Vector2.ZERO or _last_direction != Vector2.ZERO or jumping:
		_connection.send_request("exploration.input", {"x": direction.x, "z": direction.y, "jump": jumping})
	_last_direction = direction
	_jump_pending = false
