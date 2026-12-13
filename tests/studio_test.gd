extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Catalog = preload("res://shared/world_catalog.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	if studio._document.worlds.size() != 3:
		_fail("default catalog")
		return
	studio._name.text = "Greenhaven"
	studio._apply()
	studio._new_world()
	studio._id.text = "world-2"
	studio._name.text = "Duplicate"
	studio._apply()
	if studio._document.worlds.size() != 3 or not studio._status.text.contains("Duplicate ID"):
		_fail("duplicate ID")
		return
	studio._id.text = "crystal-reach"
	studio._name.text = "Crystal Reach"
	studio._apply()
	if studio._document.worlds.size() != 4:
		_fail("create")
		return
	studio._move(-1)
	if studio._document.worlds[2]["id"] != "crystal-reach":
		_fail("reorder")
		return
	studio._select(3)
	studio._remove()
	studio._on_confirmed()
	studio._confirm.hide()
	if studio._document.worlds.size() != 3:
		_fail("remove")
		return
	var path := OS.get_environment("TEST_STUDIO_CATALOG")
	studio._save_to(path)
	if studio._document.dirty or not FileAccess.file_exists(path):
		_fail("save")
		return
	var loaded := Catalog.load_file(path)
	if loaded.has("error") or loaded["worlds"] != studio._document.worlds:
		_fail("round trip")
		return
	var original := FileAccess.get_file_as_string(path)
	if Catalog.save_file(path, [{"id": "bad id", "name": "Bad"}]).is_empty() or FileAccess.get_file_as_string(path) != original:
		_fail("invalid save must preserve file")
		return
	if studio._document.open_file(path + ".missing").is_empty() or studio._document.worlds != loaded["worlds"]:
		_fail("invalid open must preserve document")
		return
	if studio._document.open_file(path) != "" or studio._document.worlds[0]["name"] != "Greenhaven":
		_fail("reopen")
		return
	studio._render(2)
	if DisplayServer.get_name() != "headless":
		await process_frame
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image == null or image.save_png("res://build/evidence/content-studio.png") != OK:
			_fail("capture")
			return
	print("STUDIO_TESTS_PASSED")
	quit()


func _fail(reason: String) -> void:
	push_error("Studio test: " + reason)
	quit(1)
