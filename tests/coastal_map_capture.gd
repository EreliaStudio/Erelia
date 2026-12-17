extends SceneTree

const Studio = preload("res://applications/content_studio/studio.gd")
const Server = preload("res://shared/server_config.gd")
const OUT := "res://build/world-assembly/"
const SEED := "wild-coast"
const SIZE := 2400


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := Studio.new()
	root.add_child(studio)
	var panel := studio._world_generation
	var plan := Server.compose("res://content/servers/official.json", SEED, {})
	var floor_data: Dictionary = plan.worlds[0].definition
	for i in range(panel._templates.item_count):
		if panel._templates.get_item_text(i) == floor_data.id + ".json":
			panel._templates.select(i)
			panel._template_changed(i)
	panel._seed.text = SEED
	panel._completed.button_pressed = true
	panel._portal.select(1)
	var scenario := panel._compose_selected()
	if scenario.has("error") or scenario.world.size != [2400, 256, 2400]:
		push_error(str(scenario.get("error", "Unexpected world size")))
		quit(1)
		return
	var terrain = scenario.terrain
	print("COAST ", terrain.seed, " ", terrain.spawn(), " ", terrain.portals[0].origin)
	var locations := {"seed": SEED, "world": scenario.world, "floor": 1, "spawn": terrain.spawn(),
		"exit": terrain.portals[0].origin, "sites": [], "configuration": scenario.configuration,
		"road_count": scenario.roads.routes.size(), "road_columns": scenario.roads.columns.size(), "issues": scenario.roads.issues}
	for site in terrain.exterior.sites:
		print(site.id, " ", site.origin, " ", site.get("interior", ""))
		var entry: Dictionary = site.duplicate()
		entry.erase("connections")
		locations.sites.append(entry)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var file := FileAccess.open(OUT + "wild-coast.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(locations, "  "))
	file.close()
	if DisplayServer.get_name() == "headless":
		quit()
		return
	await panel.render_archive(scenario, false, Vector2i(3200, 1800))
	if panel.export_png("world", OUT + "wild-coast.png") != OK:
		quit(1)
		return
	# Keep the real archive geometry and project the world-space sites
	# through the same orthographic camera as the terrain.
	var viewport: SubViewport = panel._viewport
	viewport.size = Vector2i(SIZE, SIZE)
	var camera: Camera3D = panel._camera
	camera.size = terrain.dimensions.x
	camera.position = Vector3(0, 6000, 0)
	camera.far = 10000
	camera.look_at(Vector3.ZERO, Vector3.FORWARD)
	var labels := Node2D.new()
	viewport.add_child(labels)
	labels.draw.connect(func() -> void:
		_pin(labels, camera, terrain.spawn(), "H", Color("#65dfd7"))
		_pin(labels, camera, terrain.portals[0].origin, "P", Color("#a2cdff"))
		for site in terrain.exterior.sites:
			var number := str(int(site.id.get_slice("-", 1)) + 1)
			if site.id == "grand":
				_pin(labels, camera, site.origin, "G", Color("#ff8077"))
			elif site.id.begins_with("camp-"):
				_pin(labels, camera, site.origin, number, Color("#ffcd68"))
			else:
				_pin(labels, camera, site.origin, "D" + number, Color("#d6b7ff"))
	)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var result := viewport.get_texture().get_image().save_png(OUT + "wild-coast-map.png")
	labels.free()
	studio.free()
	await process_frame
	print("COAST_MAP ", result)
	quit(result)


func _pin(canvas: Node2D, camera: Camera3D, position: Vector3, label: String, tint: Color) -> void:
	var point := camera.unproject_position(position - Vector3(0.5, 0, 0.5) * camera.size)
	var ink := Color("#122030")
	canvas.draw_circle(point, 33, ink, true, -1, true)
	canvas.draw_circle(point, 29, tint, true, -1, true)
	canvas.draw_string(ThemeDB.fallback_font, point + Vector2(-28, 10), label, HORIZONTAL_ALIGNMENT_CENTER, 56, 28, ink)
