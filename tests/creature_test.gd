extends SceneTree
const Creature = preload("res://shared/entities/creature_view.gd")
const Editor = preload("res://applications/content_studio/creature_editor.gd")
const View = preload("res://applications/client/exploration_view.gd")
const JsonFile = preload("res://shared/content_json.gd")
const CONTENT := "res://content/creatures"


func _initialize() -> void:
	create_timer(20.0).timeout.connect(func() -> void: quit(1))
	call_deferred("_test")


func _require(condition: bool, message: String) -> bool:
	if not condition:
		push_error(message)
		quit(1)
	return condition


func _test() -> void:
	var definition := Creature.load_definition(CONTENT, "hero")
	var creature := Creature.new()
	root.add_child(creature)
	if not _require(creature.configure(CONTENT, definition, false).is_empty(), "Native glTF import"):
		return
	var arm: Node3D = creature.parts["Torso/ArmL"]
	var hand: Node3D = creature.parts["Torso/ArmL/ForearmL/HandL"]
	creature.play_state("walk")
	creature.player.advance(0.1)
	var before := arm.rotation
	creature.player.advance(0.3)
	if not _require(not arm.rotation.is_equal_approx(before), "Walk animates the actual limb"):
		return
	var leg: Node3D = creature.parts["Torso/LegR"]
	var foot: Node3D = creature.parts["Torso/LegR/ShinR/FootR"]
	var old_leg_scale := leg.scale
	var foot_before := foot.global_position
	var old_scale := arm.scale
	var hand_before := hand.global_position
	creature.set_part_scale("Torso/ArmL", [1.0, 1.5, 1.0])
	if not _require(arm.scale.is_equal_approx(old_scale * Vector3(1, 1.5, 1)) and not hand.global_position.is_equal_approx(hand_before), "Proportions propagate to child joints"):
		return
	creature.set_part_scale("Torso/LegR", [1.25, 1.25, 1.0])
	if not _require(leg.scale.is_equal_approx(old_leg_scale * Vector3(1.25, 1.25, 1)) and not foot.global_position.is_equal_approx(foot_before), "Leg proportions preserve the articulated foot hierarchy"):
		return
	for state in Creature.STATES:
		creature.play_state(state)
		if not _require(creature.player.current_animation == definition["clips"][state], "Native clip " + state):
			return
	creature.update_motion(0.0, false, 3.0)
	if not _require(creature.player.current_animation == "Jump", "Jump state"):
		return
	creature.update_motion(0.0, false, -3.0)
	if not _require(creature.player.current_animation == "Fall", "Fall state"):
		return
	creature.update_motion(0.0, true, 0.0)
	if not _require(creature.player.current_animation == "Land", "Landing state"):
		return
	var invalid := definition.duplicate(true)
	invalid["parts"]["missing-node"] = [1, 1, 1]
	var bad := Creature.new()
	root.add_child(bad)
	if not _require(not bad.configure(CONTENT, invalid, false).is_empty(), "Reject unknown part"):
		return
	bad.queue_free()
	# Exercise the binary GLB importer, not just the textual fixture.
	# Wrap the same authored buffer in a standards-compliant GLB container.
	var source: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CONTENT.path_join("hero.gltf.txt")))
	var payload := Marshalls.base64_to_raw(source["buffers"][0]["uri"].get_slice(",", 1))
	source["buffers"][0].erase("uri")
	var json := JSON.stringify(source).to_utf8_buffer()
	while json.size() % 4:
		json.append(32)
	while payload.size() % 4:
		payload.append(0)
	var binary := PackedByteArray()
	binary.resize(20)
	binary.encode_u32(0, 0x46546c67)
	binary.encode_u32(4, 2)
	binary.encode_u32(8, 28 + json.size() + payload.size())
	binary.encode_u32(12, json.size())
	binary.encode_u32(16, 0x4e4f534a)
	binary.append_array(json)
	var header := PackedByteArray()
	header.resize(8)
	header.encode_u32(0, payload.size())
	header.encode_u32(4, 0x004e4942)
	binary.append_array(header)
	binary.append_array(payload)
	var file := FileAccess.open("user://creature-test.glb", FileAccess.WRITE)
	file.store_buffer(binary)
	file.close()
	var binary_definition := definition.duplicate(true)
	binary_definition["model"] = "creature-test.glb"
	var imported := Creature.new()
	root.add_child(imported)
	if not _require(imported.configure("user://", binary_definition, false).is_empty(), "Binary GLB import"):
		return
	if not _require(creature.set_attachment("right_hand", "user://", "creature-test.glb").is_empty(), "Attach to named socket"):
		return
	creature.clear_attachment("right_hand")
	if not _require(creature.sockets["right_hand"].get_child_count() == 0, "Remove accessory"):
		return
	var save := definition.duplicate(true)
	save["parts"]["Torso/ArmL"] = [1.0, 1.5, 1.0]
	if not _require(JsonFile.write("user://creature-test.json", save).is_empty(), "Save creature definition"):
		return
	if not _require(Creature.load_definition("user://", "creature-test") == save, "Round-trip creature definition"):
		return
	# Exercise the editor's actual selection, proportion control and save path.
	var workspace := "user://creature-editor-test-" + Crypto.new().generate_random_bytes(4).hex_encode()
	var folder := workspace.path_join("creatures")
	DirAccess.make_dir_recursive_absolute(folder)
	var editor := Editor.new()
	root.add_child(editor)
	editor.open_workspace(workspace)
	editor._import("user://creature-test.glb")
	if not _require(editor._creature != null and editor.is_dirty(), "Studio imports binary model"):
		return
	for i in range(editor._parts.item_count):
		if editor._parts.get_item_text(i) == "Torso/ArmL":
			editor._parts.select(i)
			editor._select_part(i)
			editor._scale[1].value = 1.5
			break
	for i in range(editor._parts.item_count):
		if editor._parts.get_item_text(i) == "Torso/LegR":
			editor._parts.select(i)
			editor._select_part(i)
			editor._scale[0].value = 1.25
			break
	# Define the socket on ArmL explicitly; the proportion loop above left LegR selected.
	for i in range(editor._parts.item_count):
		if editor._parts.get_item_text(i) == "Torso/ArmL":
			editor._parts.select(i)
			editor._select_part(i)
			break
	editor._socket.text = "test_socket"
	editor._define_socket()
	editor._save()
	if not _require(not editor.is_dirty(), "Studio saves validated creature"):
		return
	editor.open_workspace(workspace)
	if not _require(editor._creature != null and editor._definition["parts"]["Torso/ArmL"][1] == 1.5 and editor._definition["parts"]["Torso/LegR"][0] == 1.25 and editor._creature.sockets.has("test_socket"), "Studio reloads customized proportions and socket"):
		return
	# Browse a saved socket and accessory, then rebind without a stale preview.
	for i in range(1, editor._socket_list.item_count):
		if editor._socket_list.get_item_text(i) == "test_socket":
			editor._select_socket(i)
			break
	if not _require(editor._socket.text == "test_socket" and editor._parts.get_item_text(editor._parts.selected) == "Torso/ArmL", "Socket browser selects actual part"):
		return
	for i in range(1, editor._asset_list.item_count):
		if editor._asset_list.get_item_text(i) == "creature-test.glb":
			editor._asset_list.item_selected.emit(i)
			break
	editor._attach()
	if not _require(editor._creature._attachments.has("test_socket"), "Selected accessory attached"):
		return
	for i in range(editor._parts.item_count):
		if editor._parts.get_item_text(i) == "Torso/ArmR":
			editor._parts.select(i)
			editor._define_socket()
			break
	if not _require(editor._creature._attachments["test_socket"].get_parent() == editor._creature.parts["Torso/ArmR"], "Rebinding moves displayed accessory"):
		return
	editor._save()
	editor.open_workspace(workspace)
	if not _require(editor._creature._attachments["test_socket"].get_parent() == editor._creature.parts["Torso/ArmR"], "Rebinding persists"):
		return
	editor._select_socket(1)
	editor._delete_socket()
	editor._save()
	if not _require(not editor._creature.sockets.has("test_socket") and not editor._creature._attachments.has("test_socket") and not Creature.load_definition(folder, "creature-test").sockets.has("test_socket") and FileAccess.file_exists(folder.path_join("creature-test.glb")), "Socket deletion preserves model file"):
		return
	editor.queue_free()
	for filename in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(filename))
	DirAccess.remove_absolute(folder)
	DirAccess.remove_absolute(workspace)
	# Feed the real client view two entities with the same display label.
	var view := View.new()
	root.add_child(view)
	view.change_world("world-test")
	view.set_process(false)
	var snapshot := {"world_id":"world-test", "entity_id":"entity-1", "position":[0,0,0], "ready":true, "epoch":"test", "tick":1, "ack":0, "grounded":true, "vertical":0.0, "players":[
		{"entity_id":"entity-2", "name":"Same", "position":[1,0,0], "epoch":"two"},
		{"entity_id":"entity-3", "name":"Same", "position":[2,0,0], "epoch":"three"}]}
	view.apply_event("exploration.players", snapshot)
	if not _require(view._avatars.size() == 3 and view._avatars.has("entity-2") and view._avatars.has("entity-3"), "Display labels do not identify entities"):
		return
	var first := snapshot.duplicate(true)
	first["tick"] = 2
	first["parts"] = 2
	first["part"] = 0
	first["players"] = []
	view.apply_event("exploration.players", first)
	if not _require(view._avatars.size() == 3, "Incomplete visibility snapshot must not despawn"):
		return
	var second := first.duplicate(true)
	second["part"] = 1
	second["players"] = [snapshot["players"][1]]
	view.apply_event("exploration.players", second)
	if not _require(view._avatars.size() == 2 and not view._avatars.has("entity-2"), "Complete visibility set retires entity"):
		return
	view.apply_event("exploration.players", snapshot)
	if not _require(view._avatars.size() == 2, "Old visibility snapshot is ignored"):
		return
	var reentry := snapshot.duplicate(true)
	reentry["tick"] = 3
	view.apply_event("exploration.players", reentry)
	if not _require(view._avatars.size() == 3 and view._avatars.has("entity-2"), "Interest re-entry recreates exactly one visual"):
		return
	reentry["tick"] = 4
	view.apply_event("exploration.players", reentry)
	if not _require(view._avatars.size() == 3, "Repeated visibility does not duplicate entities"):
		return
	view.change_world("other-world")
	if not _require(view._avatars.is_empty(), "Transfer releases all views"):
		return
	DirAccess.remove_absolute("user://creature-test.glb")
	DirAccess.remove_absolute("user://creature-test.json")
	print("CREATURE_TEST_PASSED")
	quit()
