extends SceneTree

const Studio = preload("res://applications/content_studio/studio.tscn")

func _initialize() -> void:
	create_timer(20.0).timeout.connect(func() -> void: quit(1))
	call_deferred("_capture")

func _capture() -> void:
	if DisplayServer.get_name() == "headless":
		quit(1)
		return
	root.size = Vector2i(1280, 800)
	var studio := Studio.instantiate()
	root.add_child(studio)
	var tabs: TabContainer = studio.find_child("Editors", true, false)
	tabs.current_tab = tabs.get_tab_count() - 1
	var editor: Control = studio._creature_editor
	if editor._creature == null:
		push_error("Missing native creature preview")
		quit(1)
		return
	editor._creature.play_state("walk")
	await create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	if root.get_texture().get_image().save_png("res://build/evidence/creature-studio.png") != OK:
		quit(1)
		return
	print("CREATURE_STUDIO_CAPTURE_PASSED")
	quit()
