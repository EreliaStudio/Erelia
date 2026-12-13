extends SubViewportContainer

const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")

var _viewport := SubViewport.new()
var _camera := Camera3D.new()
var _models := Node3D.new()
var _target := Vector3.ZERO
var _distance := 60.0
var _yaw := -0.75
var _pitch := 0.72
var _extent := 60.0


func _ready() -> void:
	custom_minimum_size = Vector2(280, 190)
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	stretch = true
	add_child(_viewport)
	_viewport.world_3d = World3D.new()
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#96b8d2")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color("#dce8f4")
	environment.environment.ambient_light_energy = 0.65
	_viewport.add_child(environment)
	_viewport.add_child(_models)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55, -35, 0)
	light.light_energy = 1.15
	_viewport.add_child(light)
	_viewport.add_child(_camera)
	_camera.current = true
	_camera.fov = 48.0
	_update_camera()


# Group repeated oriented meshes into MultiMeshes. This is a finite preview,
# not the final chunk mesher. No geometry is synthesized for illustration.
func display(workspace: String, result: Dictionary, cut_height: int = -1, biome_colors: bool = false) -> String:
	var groups: Dictionary = {}
	var cells: Dictionary = result["cells"]
	var top := 0
	for point in cells:
		if cut_height >= 0 and point.y > cut_height:
			continue
		top = maxi(top, point.y + 1)
		var cell: Dictionary = cells[point]
		var id: String = result["dominant"][Vector2i(point.x, point.z)]
		var key: String = cell["voxel"] + ":" + str(cell["orientation"])
		if biome_colors:
			key += ":" + id
		if not groups.has(key):
			var loaded := JsonFile.read(workspace.path_join(cell["voxel"]))
			if loaded.has("error"):
				return loaded["error"]
			var resolved := Definition.resolve(workspace, loaded["data"])
			if resolved.has("error"):
				return resolved["error"]
			groups[key] = {"mesh": Builder.build(resolved["shape"], workspace, resolved["materials"], int(cell["orientation"])), "positions": [], "biome": id}
		groups[key]["positions"].append(Vector3(point) + Vector3(0.5, 0.5, 0.5))
	for child in _models.get_children():
		_models.remove_child(child)
		child.queue_free()
	for key in groups:
		var group: Dictionary = groups[key]
		var mesh := MultiMesh.new()
		mesh.transform_format = MultiMesh.TRANSFORM_3D
		mesh.mesh = group["mesh"]
		mesh.instance_count = group["positions"].size()
		for i in range(mesh.instance_count):
			mesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, group["positions"][i]))
		var node := MultiMeshInstance3D.new()
		node.multimesh = mesh
		if biome_colors:
			var material := StandardMaterial3D.new()
			var digest: String = str(group["biome"]).sha256_text()
			material.albedo_color = Color.from_hsv(float(digest.substr(0, 4).hex_to_int()) / 65536.0, 0.65, 0.85)
			node.material_override = material
		_models.add_child(node)
	var dimensions: Vector3i = result["size"]
	_extent = Vector3(dimensions.x, maxi(top, 1), dimensions.z).length()
	_target = Vector3(dimensions.x * 0.5, top * 0.45, dimensions.z * 0.5)
	return ""


func frame() -> void:
	_distance = maxf(4.0, _extent * 1.05)
	_update_camera()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
		if event.shift_pressed:
			_target += (-_camera.transform.basis.x * event.relative.x + _camera.transform.basis.y * event.relative.y) * (_distance / maxf(size.y, 1.0))
		else:
			_yaw -= event.relative.x * 0.01
			_pitch = clampf(_pitch + event.relative.y * 0.01, 0.08, 1.5)
		_update_camera()
		accept_event()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(2.0, _distance * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(_extent * 5.0, _distance * 1.1)
		else:
			return
		_update_camera()
		accept_event()


func _update_camera() -> void:
	_camera.position = _target + _distance * Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	_camera.far = maxf(4000.0, _distance + _extent * 4.0)
	_camera.look_at(_target)
