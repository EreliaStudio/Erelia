extends Node3D
## Presentation only: a native glTF scene and its AnimationPlayer.
const JsonFile = preload("res://shared/content_json.gd")
const STATES := ["idle", "walk", "run", "jump", "fall", "land"]
const MAX_ASSET_BYTES := 16 * 1024 * 1024
static var _scenes: Dictionary = {}

var model: Node3D
var player: AnimationPlayer
var parts: Dictionary = {}
var _base_scales: Dictionary = {}
var clips: Dictionary = {}
var sockets: Dictionary = {}
var _attachments: Dictionary = {}
var _airborne := false
var _state := ""
var _land_until := 0


static func default_definition() -> Dictionary:
	return {"model": "hero.gltf", "parts": {}, "sockets": {}, "attachments": {}, "clips": {
		"idle": "Idle", "walk": "Walk", "run": "Run", "jump": "Jump", "fall": "Fall", "land": "Land"}}


static func load_definition(root: String, id: String) -> Dictionary:
	if not JsonFile.valid_id(id):
		return {}
	var loaded := JsonFile.read(root.path_join(id + ".json"))
	return loaded.get("data", {}) if not loaded.has("error") and loaded.get("data") is Dictionary else {}


static func _asset(root: String, filename: String, cached: bool) -> Node3D:
	if filename != filename.get_file() or filename.get_extension().to_lower() not in ["glb", "gltf"]:
		return null
	var path := root.path_join(filename)
	if cached and _scenes.has(path):
		return _scenes[path].instantiate() as Node3D
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null and filename.ends_with(".gltf"):
		file = FileAccess.open(path + ".txt", FileAccess.READ)
	if file == null or file.get_length() > MAX_ASSET_BYTES:
		return null
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	# Buffer import is also available in exported builds. Do not resolve external resources:
	# Blockbench exports self-contained GLB files (the sample is embedded glTF).
	var bytes := file.get_buffer(file.get_length())
	var json: Variant
	if filename.get_extension().to_lower() == "gltf":
		json = JSON.parse_string(bytes.get_string_from_utf8())
	else:
		if bytes.size() < 20 or bytes.decode_u32(0) != 0x46546c67 or bytes.decode_u32(4) != 2 or bytes.decode_u32(8) != bytes.size() or bytes.decode_u32(16) != 0x4e4f534a:
			return null
		var length := bytes.decode_u32(12)
		if length > bytes.size() - 20:
			return null
		json = JSON.parse_string(bytes.slice(20, 20 + length).get_string_from_utf8())
	if not json is Dictionary:
		return null
	for key in ["buffers", "images", "nodes", "animations"]:
		if not json.get(key, []) is Array or json.get(key, []).size() > 512:
			return null
		for entry in json.get(key, []):
			if not entry is Dictionary:
				return null
			if entry.has("uri") and not str(entry["uri"]).begins_with("data:"):
				return null
	if document.append_from_buffer(bytes, "", state) != OK:
		return null
	var scene := document.generate_scene(state) as Node3D
	if scene == null:
		return null
	if cached:
		var packed := PackedScene.new()
		if packed.pack(scene) == OK:
			_scenes[path] = packed
	return scene


func configure(root: String, definition: Dictionary, cached: bool = true, preview: bool = false) -> String:
	if model != null:
		return "Creature already configured."
	if not definition.get("model") is String or not definition.get("parts") is Dictionary or not definition.get("clips") is Dictionary or not definition.get("sockets") is Dictionary:
		return "Invalid creature definition."
	model = _asset(root, definition["model"], cached)
	if model == null:
		return "Cannot import model. Use an embedded glTF or GLB."
	add_child(model)
	_collect(model)
	if player == null:
		return "Model has no native AnimationPlayer."
	for state in STATES:
		var clip: Variant = definition["clips"].get(state)
		if not clip is String or not player.has_animation(clip):
			if preview:
				continue
			return "Missing animation for " + state
		clips[state] = clip
		# Loop flags are presentation policy, not source animation edits.
		var library_name := StringName(str(clip).get_slice("/", 0)) if "/" in clip else StringName("")
		var library := player.get_animation_library(library_name)
		var animation := player.get_animation(clip)
		# Imported clips share resources across instances; clone the library once before modifying.
		if not library.resource_local_to_scene:
			var copy := library.duplicate(true) as AnimationLibrary
			copy.resource_local_to_scene = true
			player.remove_animation_library(library_name)
			player.add_animation_library(library_name, copy)
			animation = player.get_animation(clip)
		animation.loop_mode = Animation.LOOP_LINEAR if state in ["idle", "walk", "run", "fall"] else Animation.LOOP_NONE
	for path in definition["parts"]:
		var value: Variant = definition["parts"][path]
		if not parts.has(path) or not valid_scale(value):
			return "Invalid part scale: " + str(path)
		set_part_scale(path, value)
	for id in definition["sockets"]:
		var path: Variant = definition["sockets"][id]
		if not JsonFile.valid_id(id) or not path is String or not parts.has(path):
			return "Invalid attachment socket."
		sockets[id] = parts[path]
	var accessories: Variant = definition.get("attachments", {})
	if not accessories is Dictionary:
		return "Invalid accessory definitions."
	for socket in accessories:
		if not accessories[socket] is String:
			return "Invalid accessory model."
		var error := set_attachment(socket, root, accessories[socket])
		if not error.is_empty():
			return error
	play_state("idle")
	return ""


func _collect(node: Node) -> void:
	if node is AnimationPlayer:
		player = node
	if node is Node3D:
		var path := str(model.get_path_to(node))
		parts[path] = node
		_base_scales[path] = node.scale
	for child in node.get_children():
		_collect(child)


func set_part_scale(path: String, value: Array) -> void:
	if parts.has(path) and valid_scale(value):
		parts[path].scale = _base_scales[path] * Vector3(value[0], value[1], value[2])


static func valid_scale(value: Variant) -> bool:
	if not value is Array or value.size() != 3:
		return false
	for axis in value:
		if not (axis is float or axis is int) or not is_finite(float(axis)) or axis < 0.1 or axis > 4.0:
			return false
	return true


# Rebinding a socket moves its current accessory immediately, preserving its
# local transform, so the preview matches a reloaded creature definition.
func define_socket(id: String, path: String) -> bool:
	if not JsonFile.valid_id(id) or not parts.has(path):
		return false
	var node: Node3D = parts[path]
	if _attachments.has(id):
		var accessory: Node3D = _attachments[id]
		if accessory.get_parent() != node:
			accessory.reparent(node, false)
	sockets[id] = node
	return true


func remove_socket(id: String) -> void:
	clear_attachment(id)
	sockets.erase(id)


func set_attachment(id: String, root: String, filename: String) -> String:
	if not sockets.has(id):
		return "Unknown socket."
	var accessory := _asset(root, filename, true)
	if accessory == null:
		return "Cannot import accessory."
	clear_attachment(id)
	sockets[id].add_child(accessory)
	_attachments[id] = accessory
	return ""


func clear_attachment(id: String) -> void:
	if _attachments.has(id):
		var accessory: Node3D = _attachments[id]
		accessory.get_parent().remove_child(accessory)
		accessory.queue_free()
		_attachments.erase(id)


func play_state(state: String) -> void:
	if not clips.has(state) or _state == state:
		return
	_state = state
	player.play(clips[state], 0.12)


func update_motion(speed: float, grounded: bool, vertical: float) -> void:
	if not grounded:
		_airborne = true
		play_state("jump" if vertical > 0.15 else "fall")
		return
	if _airborne:
		_airborne = false
		_land_until = Time.get_ticks_msec() + 180
		play_state("land")
		return
	if Time.get_ticks_msec() < _land_until:
		return
	play_state("run" if speed > 4.5 else ("walk" if speed > 0.12 else "idle"))
