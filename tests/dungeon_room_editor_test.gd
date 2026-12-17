extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Room = preload("res://shared/voxel/dungeon_room.gd")
const Dungeon = preload("res://shared/voxel/dungeon_layout.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var workspace := OS.get_environment("TEST_STUDIO_ROOT")
	if workspace.is_empty():
		workspace = OS.get_user_data_dir().path_join("room-test-" + Crypto.new().generate_random_bytes(8).hex_encode())
		DirAccess.make_dir_recursive_absolute(workspace)
	studio._creating = true
	studio._workspace_selected(workspace)
	var editor := studio._room_editor
	editor.new_asset()
	editor.asset_id.text = "test-stacked"
	editor._set_coords(Vector3i.UP)
	editor._add_unit()
	editor._face.select(Room.FACES.keys().find("west"))
	editor._add_opening()
	editor._face.select(Room.FACES.keys().find("up"))
	editor._add_opening()
	# An interior and nonexistent face must be rejected immediately.
	var before := editor._faces.size()
	editor._face.select(Room.FACES.keys().find("down"))
	editor._add_opening()
	editor._set_coords(Vector3i(9, 9, 9))
	editor._add_opening()
	if editor._faces.size() != before:
		_fail("invalid interior or missing-cell face")
		return
	# Paint a valid decoration on the unit geometry, then save independently
	# from the stock prefab and use the persisted room in the generator.
	editor._palette.select(0)
	editor._edit_cell(Vector3i(0, 1, 0), false)
	editor.save()
	var path := workspace.path_join("rooms/test-stacked.json")
	if editor.dirty or not FileAccess.file_exists(path):
		_fail("save room: " + studio._status.text)
		return
	var persisted := Room.load_file(workspace, "rooms/test-stacked.json")
	if persisted.has("error") or persisted.occupied.size() != 2 or persisted.vertical.is_empty():
		_fail("reload room")
		return
	editor.load_asset("test-stacked.json")
	if editor._cells.size() != 2 or not editor._document.cells.has(Vector3i(0, 1, 0)) or editor.dirty:
		_fail("restore editor occupancy and geometry")
		return
	var dungeon := {"room_count": 2, "rooms": ["rooms/test-stacked.json"], "end": "prefabs/room-hall.json"}
	if not JsonFile.write(workspace.path_join("dungeons/test-stacked.json"), dungeon).is_empty():
		_fail("save dungeon fixture")
		return
	var kit := Composer.new(workspace).dungeon("dungeons/test-stacked.json")
	if kit.has("error") or Dungeon.new().plan(kit, "editor-round-trip").has("error"):
		_fail("generator cannot consume saved room")
		return
	# An invalid floor edit must not overwrite the valid definition.
	var saved := FileAccess.get_file_as_string(path)
	editor._edit_cell(Vector3i(3, 0, 3), true)
	editor.save()
	if FileAccess.get_file_as_string(path) != saved or not editor.dirty:
		_fail("invalid geometry overwrote valid room")
		return
	# Author both Octotile types and use their independent catalogs in a dungeon.
	var octotile := studio._octotile_editor
	octotile.load_asset("corridor-stone.json")
	octotile.new_asset()
	octotile.asset_id.text = "test-corridor"
	octotile._materials["wall"].text = "voxels/wood-block.json"
	octotile.save()
	if octotile.dirty:
		_fail("save corridor Octotile: " + studio._status.text)
		return
	octotile.new_asset()
	octotile.asset_id.text = "test-room"
	octotile._kind.select(1)
	octotile.save()
	if octotile.dirty:
		_fail("save room Octotile: " + studio._status.text)
		return
	var definitions := studio._dungeon_editor
	definitions.load_asset("test-stacked.json")
	definitions._fields.corridors.text = '["octotiles/test-corridor.json"]'
	definitions._fields.room_octotiles.text = '["octotiles/test-room.json"]'
	definitions.save()
	kit = Composer.new(workspace).dungeon("dungeons/test-stacked.json")
	if definitions.dirty or kit.has("error") or kit.octotiles.corridor[0].id != "test-corridor" or kit.octotiles.room[0].id != "test-room":
		_fail("save separate dungeon Octotile lists: " + studio._status.text)
		return
	var valid := FileAccess.get_file_as_string(workspace.path_join("dungeons/test-stacked.json"))
	definitions._fields.room_octotiles.text = '["octotiles/test-corridor.json"]'
	definitions.save()
	if FileAccess.get_file_as_string(workspace.path_join("dungeons/test-stacked.json")) != valid:
		_fail("mismatched type overwrote dungeon")
		return
	studio.queue_free()
	await process_frame
	print("DUNGEON_ROOM_EDITOR_TEST_PASSED")
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
