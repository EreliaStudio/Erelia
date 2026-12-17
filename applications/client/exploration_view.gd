extends VBoxContainer

const Chunk = preload("res://shared/voxel/chunk.gd")
const ContentRoot = preload("res://shared/content_root.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Creature = preload("res://shared/entities/creature_view.gd")
const Body = preload("res://shared/character_geometry.gd")
const Movement = preload("res://shared/movement_input.gd")
const Prediction = preload("res://applications/client/movement_prediction.gd")
const RemoteMotion = preload("res://applications/client/remote_motion.gd")
const Connection = preload("res://applications/client/connection.gd")
const ConstructionPanel = preload("res://applications/client/ui/construction_panel.gd")
const Palette = preload("res://applications/client/ui/game_theme.gd")

var _connection: Connection
var _catalog: Dictionary = {}
var _renderer := Renderer.new()
var _world_id := ""
var _identity := ""
var _local_entity_id := ""
var _squad_revision := 0
var _squad_slot := 0
var _squad_slots: Array = []
var _squad_buttons: Array[Button] = []
var _squad_mode_buttons: Array[Button] = []
var _squad_active_buttons: Array[Button] = []
var _squad_row := HBoxContainer.new()
var _squad_request := ""
var _entity_states: Dictionary = {}
var _local_visual_speed := 0.0
var _snapshot_parts: Dictionary = {}
var _ready_to_move := false
var _chunks: Dictionary = {}
# Published sky and fully enclosed chunks need no scene nodes.
var _blank: Dictionary = {}
var _triangles := Vector2i.ZERO
var _avatars: Dictionary = {}
# Latest authoritative targets, separate from interpolated presentation.
var _targets: Dictionary = {}
var _position := Vector3.ZERO
var _jump_pending := false
var _prediction := Prediction.new()
var _prediction_started := false
var _last_direction := Vector2.ZERO
var _snapshot: Dictionary = {}
var _snapshot_tick := -1
var _remote_motion: Dictionary = {}
var _extent := Vector3i.ZERO
var _chunk_bytes: Dictionary = {}
var _dirty_chunks: Dictionary = {}
var _debug_chunks: Dictionary = {}
var _mesh_revision := 0
var _collision_revision := 0
var _mesh_task := -1
var _mesh_output: Array[Dictionary] = []
const MESH_BATCH := 3
var _avatar_mesh := Body.mesh()
var _yaw := 0.75
var _pitch := 0.42
var _distance := 7.0
var _colliders_only := false
var _first_person := false
var _camera_probe := SphereShape3D.new()
var _camera_query := PhysicsShapeQueryParameters3D.new()
var _camera_ray := PhysicsRayQueryParameters3D.new()
var _camera_from := Vector3.ZERO
var _camera_to := Vector3.ZERO
var _look_from := Vector3.ZERO
var _look_to := Vector3.ZERO
var _camera_epoch := ""
var _camera_valid := false
var _mode := Label.new()
var _triangle_status := Label.new()
var _triangle_clock := 0.0

var _viewport := SubViewport.new()
var _view := SubViewportContainer.new()
var _scene := Node3D.new()
var _camera := Camera3D.new()
var _status := Label.new()
var _construction := ConstructionPanel.new()
var _city_prompt := Label.new()
var _city_markers: Dictionary = {}
var _city_parcels: Dictionary = {}
var _city_exits: Array = []
var _city_request := ""
var _building_request := false


func configure(connection: Connection) -> void:
	_connection = connection


func _ready() -> void:
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	_catalog = Chunk.catalog(ContentRoot.installed())
	_renderer.root = ContentRoot.installed()
	_renderer.references = _catalog.get("references", [])
	if not _catalog.has("error"):
		var error := _renderer.configure()
		if not error.is_empty():
			_catalog["error"] = error
	_camera_probe.radius = 0.18
	_camera_query.shape = _camera_probe
	_camera_query.collision_mask = 1
	_camera_ray.collision_mask = 1
	_view.size_flags_horizontal = SIZE_EXPAND_FILL
	_view.size_flags_vertical = SIZE_EXPAND_FILL
	_view.stretch = true
	_view.focus_mode = Control.FOCUS_ALL
	_view.custom_minimum_size = Vector2(260, 200)
	add_child(_view)
	_view.add_child(_viewport)
	_viewport.world_3d = World3D.new()
	_prediction.motion.attach(_viewport.world_3d.space)
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_viewport.add_child(_scene)
	_create_city_hud()
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#99bad6")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color("#e0e9fa")
	environment.environment.ambient_light_energy = 0.7
	_scene.add_child(environment)
	var light := DirectionalLight3D.new()
	light.layers = 3
	light.light_cull_mask = 3
	light.rotation_degrees = Vector3(-55, -35, 0)
	light.light_energy = 1.15
	_scene.add_child(light)
	_scene.add_child(_camera)
	_camera.current = true
	_camera.cull_mask = 1
	_camera.fov = 70
	_camera.far = 150
	_view.gui_input.connect(_camera_input)
	var controls := Label.new()
	controls.text = "Click view · ZQSD / WASD · Space: jump · MMB: orbit · Wheel: zoom · F5: camera · F7: colliders · F: interact"
	controls.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(controls)
	for slot in range(3):
		var button := Button.new()
		button.text = "Hero %d" % (slot + 1)
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(_select_hero.bind(slot))
		_squad_buttons.append(button)
		var group := VBoxContainer.new()
		group.add_child(button)
		var mode := Button.new()
		mode.text = "Follow"
		mode.focus_mode = Control.FOCUS_NONE
		mode.pressed.connect(_toggle_hero_mode.bind(slot))
		_squad_mode_buttons.append(mode)
		group.add_child(mode)
		var active := Button.new()
		active.focus_mode = Control.FOCUS_NONE
		active.text = "Remove"
		active.pressed.connect(_toggle_hero_active.bind(slot))
		_squad_active_buttons.append(active)
		group.add_child(active)
		_squad_row.add_child(group)
	_squad_row.hide()
	add_child(_squad_row)
	add_child(_mode)
	add_child(_triangle_status)
	_update_mode()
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
	_city_markers.clear()
	_city_parcels.clear()
	_city_exits.clear()
	_city_request = ""
	_close_construction()
	_ready_to_move = false
	_jump_pending = false
	for node in _chunks.values():
		_scene.remove_child(node)
		node.queue_free()
	for node in _avatars.values():
		_scene.remove_child(node)
		node.queue_free()
	_collision_revision += 1
	_chunks.clear()
	_blank.clear()
	_triangles = Vector2i.ZERO
	_chunk_bytes.clear()
	_dirty_chunks.clear()
	_debug_chunks.clear()
	_camera_valid = false
	_prediction.reset("", Vector3.ZERO)
	_prediction_started = false
	_last_direction = Vector2.ZERO
	_snapshot.clear()
	_snapshot_tick = -1
	_remote_motion.clear()
	_extent = Vector3i.ZERO
	_avatars.clear()
	_local_entity_id = ""
	_squad_revision = 0
	_squad_slots.clear()
	_squad_request = ""
	_squad_row.hide()
	_entity_states.clear()
	_local_visual_speed = 0.0
	_snapshot_parts.clear()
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
		"city.changed":
			_city_markers = data.get("markers", {})
			_city_parcels = data.get("parcels", {})
			_city_exits = data.get("exits", [])
			if _city_request.is_empty() and _construction.visible:
				_close_construction()
		"exploration.reset":
			if not _vector(data.get("position")):
				return
			change_world(_world_id)
			_position = Vector3(data["position"][0], data["position"][1], data["position"][2])
			if _vector(data.get("size")):
				_extent = Chunk.point(data["size"])
			_prediction.reset(str(data.get("epoch", "")), _position)
			if Movement.integer(data.get("tick"), 0, Movement.MAX_SEQUENCE):
				_snapshot_tick = int(data["tick"]) - 1
			if _vector(data.get("facing")):
				_yaw = atan2(-float(data.facing[0]), -float(data.facing[2]))
		"exploration.chunk":
			if not _vector(data.get("coordinate")) or not data.get("cells") is String:
				return
			var coordinate := Chunk.point(data["coordinate"])
			if _chunk_bytes.has(coordinate):
				return
			var bytes := Chunk.decode(data["cells"], _renderer.references.size())
			if bytes.is_empty():
				show_error("Invalid chunk payload.")
				return
			_collision_revision += 1
			_chunk_bytes[coordinate] = bytes
			if Chunk.is_empty(bytes):
				_blank[coordinate] = true
			else:
				_rebuild_around(coordinate)
		"exploration.unload":
			if not _vector(data.get("coordinate")):
				return
			var coordinate := Chunk.point(data["coordinate"])
			if _chunk_bytes.has(coordinate) and not Chunk.is_empty(_chunk_bytes[coordinate]):
				_rebuild_around(coordinate)
			_retire_mesh(coordinate)
			_chunk_bytes.erase(coordinate)
			_dirty_chunks.erase(coordinate)
		"exploration.players":
			if not _vector(data.get("position")) or not data.get("ready") is bool or not data.get("players") is Array:
				return
			if not data.get("epoch") is String or not Movement.integer(data.get("tick"), 0, Movement.MAX_SEQUENCE) or not Movement.integer(data.get("ack"), 0, Movement.MAX_SEQUENCE):
				return
			if not data.get("grounded") is bool or not (data.get("vertical") is int or data.get("vertical") is float) or not is_finite(float(data["vertical"])):
				return
			var tick := int(data["tick"])
			if tick <= _snapshot_tick:
				return
			if data.has("parts"):
				if not Movement.integer(data.get("parts"), 2, 8) or not Movement.integer(data.get("part"), 0, int(data["parts"]) - 1):
					return
				if data["part"] == 0:
					_snapshot_parts = {"tick": tick, "epoch": data["epoch"], "count": data["parts"], "next": 0, "players": []}
				if _snapshot_parts.get("tick") != tick or _snapshot_parts.get("epoch") != data["epoch"] or _snapshot_parts.get("count") != data["parts"] or _snapshot_parts.get("next") != data["part"]:
					return
				_snapshot_parts["players"].append_array(data["players"])
				_snapshot_parts["next"] += 1
				if _snapshot_parts["next"] < data["parts"]:
					return
				data["players"] = _snapshot_parts["players"]
			_snapshot_parts.clear()
			_snapshot_tick = tick
			_snapshot = data
			if not data.get("entity_id") is String or data["entity_id"].is_empty():
				return
			var previous_local := _local_entity_id
			_local_entity_id = data["entity_id"]
			if previous_local != _local_entity_id:
				_remote_motion.erase(_local_entity_id)
				_remote_motion.erase(previous_local)
				_entity_states.erase(_local_entity_id)
				_camera_valid = false
				_local_visual_speed = 0.0
				_last_direction = Vector2.ZERO
				_jump_pending = false
				_ready_to_move = false
				if _avatars.has(previous_local):
					_avatars[previous_local].show()
			_apply_squad(data.get("squad", {}))
			var wanted: Dictionary = {}
			var labels: Dictionary = {}
			var at := Vector3(data["position"][0], data["position"][1], data["position"][2])
			if data["ready"]:
				wanted[_local_entity_id] = at
				labels[_local_entity_id] = _identity
			for player in data["players"]:
				if player is Dictionary and player.get("name") is String and player.get("entity_id") is String and player["entity_id"] != _local_entity_id and player.get("epoch") is String and _vector(player.get("position")):
					var name_key: String = player["entity_id"]
					labels[name_key] = player["name"]
					_entity_states[name_key] = player
					var point := Vector3(player["position"][0], player["position"][1], player["position"][2])
					wanted[name_key] = point
					if not _remote_motion.has(name_key):
						_remote_motion[name_key] = RemoteMotion.new()
					_remote_motion[name_key].push(player["epoch"], tick, point, Time.get_ticks_usec())
			for name_key in _avatars.keys():
				if not wanted.has(name_key):
					var node: Node3D = _avatars[name_key]
					_scene.remove_child(node)
					node.queue_free()
					_avatars.erase(name_key)
					_remote_motion.erase(name_key)
					_entity_states.erase(name_key)
			for name_key in wanted:
				if not _avatars.has(name_key):
					_avatars[name_key] = _avatar(labels[name_key], wanted[name_key], name_key == _local_entity_id, str(_entity_states.get(name_key, {}).get("model", "hero")))
			for name_key in wanted:
				var avatar: Node3D = _avatars[name_key]
				var tag: Label3D = avatar.get_node_or_null("NameTag")
				if tag != null:
					tag.text = "You" if name_key == _local_entity_id else labels[name_key]
				var debug: MeshInstance3D = avatar.get_node_or_null("ColliderMesh")
				if debug != null and debug.material_override is StandardMaterial3D:
					debug.material_override.albedo_color = Color("#f3d16b") if name_key == _local_entity_id else Color("#ff9063")
			_targets = wanted
			_update_mode()
			_status.text = "%s | %d chunks | %d other entities | %.1f, %.1f, %.1f" % [_world_id, _chunk_bytes.size(),
				maxi(0, _avatars.size() - int(data["ready"])), at.x, at.y, at.z]

func _apply_squad(value: Variant) -> void:
	if not value is Dictionary or not Movement.integer(value.get("revision"), 1, Movement.MAX_SEQUENCE) or not Movement.integer(value.get("controlled_slot"), 0, 2) or not value.get("slots") is Array or value["slots"].size() != 3:
		_squad_revision = 0
		_squad_slots.clear()
		_squad_row.hide()
		return
	for index in range(3):
		var entry: Variant = value["slots"][index]
		if not entry is Dictionary or not Movement.integer(entry.get("slot"), index, index) or not entry.get("entity_id") is String or not entry.get("ready") is bool:
			_squad_revision = 0
			_squad_slots.clear()
			_squad_row.hide()
			return
	_squad_revision = int(value["revision"])
	_squad_slot = int(value["controlled_slot"])
	_squad_slots = value["slots"]
	for slot in range(3):
		var button := _squad_buttons[slot]
		button.text = "%sHero %d" % ["• " if slot == _squad_slot else "", slot + 1]
		button.disabled = slot == _squad_slot or not _squad_slots[slot].get("ready", false) or not _squad_request.is_empty()
		var active: bool = _squad_slots[slot].get("active", true)
		var toggle := _squad_active_buttons[slot]
		toggle.text = "Remove" if active else "Activate"
		toggle.disabled = slot == _squad_slot or not _squad_request.is_empty() or (active and not _squad_slots[slot].get("ready", false))
		var mode := _squad_mode_buttons[slot]
		mode.text = ("Stay" if int(_squad_slots[slot].get("mode", 0)) == 1 else "Follow")
		if slot != _squad_slot and _squad_slots[slot].get("status") in ["waiting", "blocked"]:
			mode.text += " (" + str(_squad_slots[slot].status) + ")"
		mode.disabled = slot == _squad_slot or not _squad_slots[slot].get("ready", false) or not _squad_request.is_empty()
	_squad_row.show()


func _toggle_hero_active(slot: int) -> void:
	if _connection == null or _squad_revision == 0 or slot == _squad_slot or slot < 0 or slot >= _squad_slots.size() or not _squad_request.is_empty():
		return
	_squad_request = _connection.send_request("squad.active", {"slot": slot, "active": not _squad_slots[slot].get("active", true), "revision": _squad_revision})
	if not _squad_request.is_empty():
		for button in _squad_buttons + _squad_mode_buttons + _squad_active_buttons:
			button.disabled = true
		_view.grab_focus()


func _toggle_hero_mode(slot: int) -> void:
	if _connection == null or _squad_revision == 0 or slot < 0 or slot >= _squad_slots.size() or not _squad_request.is_empty():
		return
	var next := 1 - int(_squad_slots[slot].get("mode", 0))
	_squad_request = _connection.send_request("squad.mode", {"slot": slot, "mode": next, "revision": _squad_revision})
	if not _squad_request.is_empty():
		for button in _squad_buttons + _squad_mode_buttons + _squad_active_buttons:
			button.disabled = true
		_view.grab_focus()


func _select_hero(slot: int) -> void:
	if _connection == null or _squad_revision == 0 or slot < 0 or slot >= _squad_slots.size() or slot == _squad_slot or not _squad_request.is_empty() or not _squad_slots[slot].get("ready", false):
		return
	_squad_request = _connection.send_request("squad.select", {"slot": slot, "revision": _squad_revision})
	if not _squad_request.is_empty():
		for button in _squad_buttons + _squad_mode_buttons + _squad_active_buttons:
			button.disabled = true
		_jump_pending = false
		_view.grab_focus()


func _create_city_hud() -> void:
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.add_child(_construction)
	_construction.hide()
	_construction.closed.connect(_close_construction)
	_construction.construction_requested.connect(_build)
	_city_prompt.theme = Palette.create()
	_city_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_city_prompt.add_theme_color_override("font_shadow_color", Color.BLACK)
	_city_prompt.add_theme_constant_override("shadow_offset_x", 1)
	_city_prompt.add_theme_constant_override("shadow_offset_y", 1)
	_city_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view.add_child(_city_prompt)
	_city_prompt.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_city_prompt.offset_top = -55
	_city_prompt.offset_bottom = -18
	_city_prompt.hide()


func _nearby_marker() -> String:
	if not _ready_to_move:
		return ""
	var best := ""
	var distance := 4.0
	for key in _city_markers:
		var marker: Dictionary = _city_markers[key]
		if marker.get("service") not in ["construction", "site"] or not _vector(marker.get("position")):
			continue
		var point: Array = marker["position"]
		var current := _position.distance_to(Vector3(point[0], point[1], point[2]))
		if current <= distance:
			distance = current
			best = key
	return best


func _update_city_prompt() -> void:
	var marker := _nearby_marker()
	_city_prompt.visible = not marker.is_empty() and not _construction.visible
	if _city_prompt.visible:
		if _city_markers[marker]["service"] == "site":
			_city_prompt.text = "F — " + str(_city_markers[marker]["name"])
			return
		_city_prompt.text = "F — " + ("Installation cart" if marker.begins_with("cart:") else "Guild desk")


func _interact() -> void:
	if _nearby_marker().is_empty() or not _city_request.is_empty() or _connection == null:
		return
	_building_request = false
	var service: String = _city_markers[_nearby_marker()]["service"]
	_city_request = _connection.send_request("site.interact" if service == "site" else "city.open", {})


func _build(id: String, level: int) -> void:
	if not _city_request.is_empty() or _connection == null:
		return
	_building_request = true
	_city_request = _connection.send_request("city.build", {"building_id": id, "level": level})
	if not _city_request.is_empty():
		_construction.set_pending()


func _close_construction() -> void:
	_construction.hide()
	if is_visible_in_tree():
		_view.grab_focus()


func apply_response(message: Dictionary) -> void:
	if not _squad_request.is_empty() and message.get("id") == _squad_request:
		_squad_request = ""
		if not _squad_slots.is_empty():
			_apply_squad({"revision": _squad_revision, "controlled_slot": _squad_slot, "slots": _squad_slots})
		if not message.get("ok", false):
			_status.text = str(message.get("error", {}).get("message", "Hero unavailable."))
		return
	if _city_request.is_empty() or message.get("id") != _city_request:
		return
	_city_request = ""
	if not message.get("ok", false):
		var error: String = message.get("error", {}).get("message", "Construction unavailable.")
		if _construction.visible:
			_construction.show_failure(error)
		else:
			_status.text = error
		return
	if _building_request:
		_close_construction()
	elif message.get("result", {}).get("entries") is Array:
		_construction.display(message["result"]["entries"])
		_construction.show()


func _avatar(label: String, at: Vector3, local: bool, model_id: String) -> Node3D:
	var node := Node3D.new()
	_scene.add_child(node)
	node.position = at
	var creature := Creature.new()
	creature.name = "Creature"
	node.add_child(creature)
	var root := ContentRoot.installed().path_join("creatures")
	var error := creature.configure(root, Creature.load_definition(root, model_id))
	if not error.is_empty():
		push_warning(error)
		node.remove_child(creature)
		creature.queue_free()
		var fallback := MeshInstance3D.new()
		fallback.mesh = _avatar_mesh
		fallback.position = Body.CENTER
		node.add_child(fallback)
	var debug := MeshInstance3D.new()
	debug.name = "ColliderMesh"
	debug.mesh = _avatar_mesh
	debug.position = Body.CENTER
	debug.layers = 2
	var debug_material := StandardMaterial3D.new()
	debug_material.albedo_color = Color("#f3d16b") if local else Color("#ff9063")
	debug.material_override = debug_material
	node.add_child(debug)
	var tag := Label3D.new()
	tag.name = "NameTag"
	tag.layers = 1
	tag.text = "You" if local else label
	tag.position.y = 2.15
	tag.font_size = 32
	tag.pixel_size = 0.006
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	node.add_child(tag)
	return node


func _update_mode() -> void:
	_camera.cull_mask = 2 if _colliders_only else 1
	_mode.text = ("COLLIDERS ONLY" if _colliders_only else "Textured world") + (" | First person" if _first_person else " | Third person")
	if _avatars.has(_local_entity_id):
		_avatars[_local_entity_id].visible = not _first_person


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode in [KEY_1, KEY_2, KEY_3] and _view.has_focus() and not _construction.visible and _squad_revision > 0:
		_select_hero(event.keycode - KEY_1)
	elif event.keycode == KEY_F and _view.has_focus() and not _construction.visible:
		_interact()
	elif event.keycode == KEY_ESCAPE and _construction.visible:
		_close_construction()
	elif event.keycode == KEY_F7:
		_colliders_only = not _colliders_only
		_debug_chunks.clear()
		for coordinate in _chunks:
			if _colliders_only:
				_debug_chunks[coordinate] = true
			else:
				Renderer.remove_debug_mesh(_chunks[coordinate])
	elif event.keycode == KEY_F5:
		_first_person = not _first_person
	else:
		return
	_update_mode()
	get_viewport().set_input_as_handled()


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
	_flush_meshes()
	_update_city_prompt()
	_triangle_clock += delta
	if _triangle_clock >= 0.25:
		_triangle_clock = 0.0
		_update_triangle_status()
	if _camera_valid and is_physics_processing():
		var fraction := clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
		_camera.position = _camera_from.lerp(_camera_to, fraction)
		var target := _look_from.lerp(_look_to, fraction)
		if not _camera.position.is_equal_approx(target):
			_camera.look_at(target)
	var now := Time.get_ticks_usec()
	for name_key in _avatars:
		var node: Node3D = _avatars[name_key]
		var previous := node.position
		var grounded := true
		var vertical := 0.0
		var visual: Node3D = node.get_node_or_null("Creature")
		var facing := visual.rotation.y if visual != null else 0.0
		var speed := 0.0
		if name_key == _local_entity_id:
			node.position = _prediction.presentation(delta)
			grounded = _prediction.motion.grounded
			vertical = _prediction.motion.vertical
			if _last_direction.length_squared() > 0.000001:
				facing = atan2(_last_direction.x, _last_direction.y)
		elif _remote_motion.has(name_key):
			node.position = _remote_motion[name_key].sample(now, delta)
			var state: Dictionary = _entity_states.get(name_key, {})
			var pose := int(state.get("pose", 0))
			grounded = pose not in [3, 4]
			vertical = 1.0 if pose == 3 else (-1.0 if pose == 4 else 0.0)
			facing = state.get("facing", facing)
			speed = 5.0 if pose == 2 else (4.0 if pose == 1 else 0.0)
		if name_key == _local_entity_id and delta > 0.0:
			var change := node.position - previous
			var measured := Vector2(change.x, change.z).length() / delta
			_local_visual_speed = lerpf(_local_visual_speed, minf(measured, 4.0), minf(delta * 12.0, 1.0))
			speed = _local_visual_speed
		if visual != null:
			visual.rotation.y = lerp_angle(visual.rotation.y, facing, minf(delta * 15.0, 1.0))
			visual.update_motion(speed, grounded, vertical)


# The same conservative neighborhood used by the server, but only
# fully published, current client collision chunks qualify.
func _region_known(at: Vector3) -> bool:
	if _extent == Vector3i.ZERO:
		return false
	var low := Chunk.coordinate(at - Vector3(0.9, 1.5, 0.9))
	var high := Chunk.coordinate(at + Vector3(0.9, 3.1, 0.9))
	var limit := Chunk.coordinate(Vector3(_extent - Vector3i.ONE))
	for y in range(maxi(0, low.y), mini(limit.y, high.y) + 1):
		for z in range(maxi(0, low.z), mini(limit.z, high.z) + 1):
			for x in range(maxi(0, low.x), mini(limit.x, high.x) + 1):
				var coordinate := Vector3i(x, y, z)
				if _dirty_chunks.has(coordinate) or (not _chunks.has(coordinate) and not _blank.has(coordinate)):
					return false
	return true


func _movement_direction() -> Vector2:
	if is_visible_in_tree() and _view.has_focus() and not _construction.visible:
		var forward := Vector2(-sin(_yaw), -cos(_yaw))
		var right := Vector2(cos(_yaw), -sin(_yaw))
		var f := int(Input.is_key_pressed(KEY_Z) or Input.is_key_pressed(KEY_W)) - int(Input.is_key_pressed(KEY_S))
		var r := int(Input.is_key_pressed(KEY_D)) - int(Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_A))
		return (forward * f + right * r).limit_length(1.0)
	return Vector2.ZERO


func _movement_jump() -> bool:
	return _jump_pending and _view.has_focus() and not _construction.visible


func _simulate_local() -> void:
	if not _snapshot.is_empty():
		var snapshot := _snapshot
		_snapshot = {}
		var at := Vector3(snapshot["position"][0], snapshot["position"][1], snapshot["position"][2])
		if snapshot["epoch"] != _prediction.epoch:
			_prediction_started = false
			_last_direction = Vector2.ZERO
			_jump_pending = false
		_prediction.reconcile(snapshot, at, _region_known, _collision_revision)
		_ready_to_move = snapshot["ready"]
		if not _ready_to_move:
			_prediction_started = false
			_jump_pending = false
	if _ready_to_move and _connection != null and _squad_request.is_empty():
		var direction := _movement_direction()
		var jumping := _movement_jump()
		if not jumping:
			_jump_pending = false
		_prediction_started = _prediction_started or direction != Vector2.ZERO or jumping
		# Idle grounded observers need no repeated zero commands. Release a
		# held direction once, and continue simulating airborne controls.
		if _prediction_started and (direction != Vector2.ZERO or _last_direction != Vector2.ZERO or jumping or not _prediction.motion.grounded):
			var command := _prediction.command(direction, jumping)
			if not command.is_empty() and not _connection.send_request("exploration.input", command).is_empty():
				_prediction.record(command, _region_known, _collision_revision)
				_last_direction = direction
				_jump_pending = false
	_position = _prediction.motion.position


# Camera queries use the exact streamed triangle shapes in the viewport's
# physics space. No decorated voxel mesh or AABB participates.
func _physics_process(_delta: float) -> void:
	_simulate_local()
	if not is_visible_in_tree():
		_camera_valid = false
		return
	var target := _position + _prediction.correction + Vector3(0, 1.58, 0)
	var offset := Vector3(sin(_yaw) * cos(_pitch), sin(_pitch), cos(_yaw) * cos(_pitch))
	if _first_person:
		_set_camera_sample(target, target - offset)
		return
	var desired := offset * _distance
	var query := _camera_query
	query.transform = Transform3D(Basis.IDENTITY, target)
	query.motion = desired
	var state := _viewport.world_3d.direct_space_state
	var fractions := state.cast_motion(query)
	var fraction := fractions[0] if fractions.size() == 2 else 1.0
	_camera_ray.from = target
	_camera_ray.to = target + desired
	var hit := state.intersect_ray(_camera_ray)
	if not hit.is_empty():
		fraction = minf(fraction, maxf(0.0, (target.distance_to(hit["position"]) - 0.2) / _distance))
	_set_camera_sample(target + desired * maxf(0.02, fraction - 0.01), target)


# Physics computes safe endpoints; the render callback interpolates them.
# Snap on relocation, large corrections or a potentially obstructed camera
# path. Do not query the physics space from the render callback.
func _set_camera_sample(at: Vector3, looking_at: Vector3) -> void:
	var continuous := _camera_valid and _camera_epoch == _prediction.epoch and _look_to.distance_to(looking_at) <= 0.5 and _camera_to.distance_to(at) <= 0.5
	if continuous and not _camera_to.is_equal_approx(at):
		var query := _camera_query
		query.transform = Transform3D(Basis.IDENTITY, _camera_to)
		query.motion = at - _camera_to
		var fractions := _viewport.world_3d.direct_space_state.cast_motion(query)
		continuous = fractions.size() == 2 and fractions[0] >= 0.999
	_camera_from = _camera_to if continuous else at
	_look_from = _look_to if continuous else looking_at
	_camera_to = at
	_look_to = looking_at
	_camera_epoch = _prediction.epoch
	_camera_valid = true


# Coalesce neighboring chunk updates and keep the network and input loop
# responsive during large terrain changes. Every queued mesh uses the newest
# local bytes and neighbor bytes when it is rebuilt.
func _rebuild_around(coordinate: Vector3i) -> void:
	_mesh_revision += 1
	var bytes: PackedByteArray = _chunk_bytes[coordinate]
	_dirty_chunks[coordinate] = _mesh_revision
	for side in Geometry.DIRECTIONS:
		if _chunk_bytes.has(coordinate + side) and Chunk.touches(bytes, _chunk_bytes[coordinate + side], side):
			_dirty_chunks[coordinate + side] = _mesh_revision


func _flush_meshes() -> void:
	var deadline := Time.get_ticks_usec() + 4000
	var count := 0
	if _mesh_task >= 0 and WorkerThreadPool.is_task_completed(_mesh_task):
		WorkerThreadPool.wait_for_task_completion(_mesh_task)
		_mesh_task = -1
	if _mesh_task < 0:
		# A payload is immutable once published by its worker. Revisions
		# reject world resets and stale neighbor snapshots before GPU upload.
		while not _mesh_output.is_empty():
			var entry: Dictionary = _mesh_output.pop_front()
			var coordinate: Vector3i = entry["coordinate"]
			if not _chunk_bytes.has(coordinate) or _dirty_chunks.get(coordinate, -1) != entry["revision"]:
				continue
			_dirty_chunks.erase(coordinate)
			_publish_mesh(coordinate, entry["prepared"])
			count += 1
			if count >= MESH_BATCH or Time.get_ticks_usec() >= deadline:
				break
		if _mesh_output.is_empty() and not _dirty_chunks.is_empty():
			_schedule_meshes()
	# Debug meshes also respect the frame work budget.
	for coordinate in _debug_chunks.keys():
		if count >= MESH_BATCH or (count > 0 and Time.get_ticks_usec() >= deadline):
			break
		_debug_chunks.erase(coordinate)
		if _colliders_only and _chunks.has(coordinate):
			Renderer.ensure_debug_mesh(_chunks[coordinate])
			count += 1


func _schedule_meshes() -> void:
	var center := Chunk.coordinate(_position)
	var ordered := _dirty_chunks.keys()
	if ordered.size() > MESH_BATCH:
		ordered.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
			return (a - center).length_squared() < (b - center).length_squared())
	var jobs: Array[Dictionary] = []
	for coordinate: Vector3i in ordered:
		var neighbors: Dictionary = {}
		for side in Geometry.DIRECTIONS:
			if _chunk_bytes.has(coordinate + side):
				neighbors[side] = _chunk_bytes[coordinate + side]
		jobs.append({"coordinate": coordinate, "revision": _dirty_chunks[coordinate],
			"bytes": _chunk_bytes[coordinate], "neighbors": neighbors})
		if jobs.size() >= MESH_BATCH:
			break
	var renderer := _renderer
	var output: Array[Dictionary] = []
	_mesh_output = output
	_mesh_task = WorkerThreadPool.add_task(func() -> void:
		for job in jobs:
			output.append({"coordinate": job["coordinate"], "revision": job["revision"],
				"prepared": renderer.prepare(job["bytes"], job["neighbors"])}))


func _retire_mesh(coordinate: Vector3i) -> void:
	_collision_revision += 1
	_blank.erase(coordinate)
	_debug_chunks.erase(coordinate)
	if not _chunks.has(coordinate):
		return
	var previous: Node3D = _chunks[coordinate]
	_triangles -= _counts(previous)
	_scene.remove_child(previous)
	previous.queue_free()
	_chunks.erase(coordinate)


func _publish_mesh(coordinate: Vector3i, prepared: Dictionary) -> void:
	if prepared["surfaces"].is_empty() and prepared["faces"].is_empty():
		_retire_mesh(coordinate)
		_blank[coordinate] = true
		return
	var node := _renderer.publish(coordinate, prepared, false)
	if node == null:
		show_error("Missing visual asset.")
		return
	_retire_mesh(coordinate)
	_scene.add_child(node)
	_chunks[coordinate] = node
	_triangles += _counts(node)
	if _colliders_only:
		_debug_chunks[coordinate] = true


static func _counts(node: Node3D) -> Vector2i:
	return Vector2i(node.get_meta("visual_triangles", 0), node.get_meta("collision_triangles", 0))


func _exit_tree() -> void:
	_prediction.motion.close()
	if _mesh_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_mesh_task)
		_mesh_task = -1
	_mesh_output.clear()


func triangle_counts() -> Vector2i:
	return _triangles


func _update_triangle_status() -> void:
	var counts := triangle_counts()
	var primitives := _viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)
	_triangle_status.text = "Terrain mesh triangles | Visual: %d | Collision: %d | Frame primitives: %s" % [
		counts.x, counts.y, str(primitives) if DisplayServer.get_name() != "headless" else "N/A"]
