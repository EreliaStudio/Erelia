extends SceneTree

const Example = preload("res://applications/content_studio/world_example.gd")
const Overlay = preload("res://applications/server/world/city_overlay.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const OUT := "res://build/world-assembly/"
const LEVELS := {"guild-hall": 2, "forge": 1, "workshop": 1, "mage-tower": 1}

var _renderer := Renderer.new()
var _camera := Camera3D.new()
var _scene := Node3D.new()


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(1920, 1200) if "--coast" in OS.get_cmdline_user_args() else Vector2i(1280, 800)
	root.add_child(_scene)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#99bad6")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.62
	root.add_child(environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 480
	root.add_child(sun)
	root.add_child(_camera)
	_camera.current = true
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_renderer.root = "res://content"
	_renderer.references = Chunk.catalog(_renderer.root)["references"]
	if not _renderer.configure(false).is_empty():
		quit(1)
		return
	if "--coast" in OS.get_cmdline_user_args():
		await _coast()
		return
	for stage in ["cart", "hall", "town", "airport"]:
		var id := 2 if stage == "airport" else 1
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://content/worlds/world-%d.json" % id))
		var levels: Dictionary = {} if stage == "cart" else ({"guild-hall": 1} if stage == "hall" else LEVELS)
		var active: bool = stage in ["town", "airport"]
		var scenario := Example.compose("res://content", data, "erelia", levels, {"roads": true, "completed": active, "portal": "Open" if active else "Closed"})
		if scenario.has("error"):
			push_error(scenario["error"])
			quit(1)
			return
		var terrain = scenario["terrain"]
		var center: Vector3 = terrain.spawn()
		if stage == "airport":
			for site in terrain.exterior.sites:
				if site.id == "air-1-a":
					center = site.marker
			_load(scenario, center, 2, 2)
			await _capture(stage, center + Vector3.UP * 2, 22)
			for site in terrain.exterior.sites:
				if site.id == "air-1-b":
					center = site.marker
			_load(scenario, center, 2, 2)
			await _capture("airport-return", center + Vector3.UP * 2, 22)
		elif stage == "town":
			_load(scenario, center, 8, 3)
			await _capture("island", center - Vector3.UP * 8, 218)
			await _capture(stage, center, 119)
			for route in scenario.roads.routes:
				if route.id == "forward":
					var midpoint: Vector2i = route.centers[route.centers.size() / 2]
					var surface: int = terrain.surface_at(midpoint.x, midpoint.y)
					await _capture("road", Vector3(midpoint.x, surface, midpoint.y), 48)
			for site in terrain.exterior.sites:
				if site.id == "camp-0" or site.id == "dungeon-0":
					await _capture(site.id, site.marker + Vector3.UP * 2, 21)
			await _capture("portal", terrain.portals[0].arrival + Vector3.UP * 2, 20)
			for site in terrain.exterior.sites:
				if site.id == "dungeon-0":
					await _rooms(scenario, site, "rooms")
		else:
			_load(scenario, center, 4, 2)
			await _capture(stage, center, 90)
	print("WORLD_ASSEMBLY_CAPTURE_PASSED")
	quit()


func _coast() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://content/worlds/world-4.json"))
	var levels := {"guild-hall": 2, "forge": 2, "workshop": 2, "mage-tower": 2}
	var scenario := Example.compose("res://content", data, "wild-coast", levels, {"roads": true, "role": 0, "completed": true, "portal": "Open"})
	if scenario.has("error"):
		push_error(scenario["error"])
		quit(1)
		return
	var town: Vector3 = scenario.terrain.spawn()
	if not scenario.roads.issues.is_empty():
		push_error(str(scenario.roads.issues))
		quit(1)
		return
	_load(scenario, town, 6, 3)
	await _capture("coast-town", town, 126)
	var index := 0
	for span in scenario.overlay.wall_spans:
		var middle := Vector2(span.from + span.to) * 0.5
		await _capture("coast-wall-%d" % index, Vector3(middle.x, span.height, middle.y), 36)
		index += 1
	var portal := Vector3(scenario.terrain.portals[0].origin)
	_load(scenario, portal, 3, 3)
	await _capture("coast-exit", portal + Vector3.UP * 1.5, 33)
	for route in scenario.roads.routes:
		if route.id in ["camp-0", "camp-4", "camp-7", "camp-9", "dungeon-1", "dungeon-3"]:
			var point: Vector2i = route.centers[route.centers.size() / 2]
			var center := Vector3(point.x, scenario.roads.columns[point].height, point.y)
			_load(scenario, center, 5, 3)
			await _capture("coast-road-" + route.id, center, 80)
	for site in scenario.terrain.exterior.sites:
		if site.id == "camp-0" or site.has("interior"):
			var side: int = site.footprint.size.x
			_load(scenario, site.marker, 5 if side == 64 else 3, 3)
			await _capture("coast-" + site.id, site.marker + Vector3.UP * side * 0.10, maxf(19, side * 1.38))
			if site.has("interior"):
				await _capture("coast-gate-" + site.id, site.marker + Vector3.UP * 2, 14)
		if site.has("interior"):
			await _rooms(scenario, site, "rooms-" + site.id)
	print("COAST_CHUNKS_PASSED")
	quit()


func _rooms(scenario: Dictionary, site: Dictionary, label: String) -> void:
	var area: Rect2i = site.interior
	var target := Vector3(area.get_center().x + 0.5, site.gate.y + 3.5 * (site.floors - 1), area.get_center().y + 0.5)
	_load(scenario, target, ceili(float(maxi(area.size.x, area.size.y)) / 32.0) + 1, 2)
	await _capture(label, target, maxf(area.size.x / 1.42, area.size.y) * 1.34)
	if site.id == "grand":
		await _capture("gate-interior", Vector3(site.gate) + Vector3(4, 1, 0), 17)
		for edge in site.passages:
			if edge.rise == 1:
				var center := Vector3(edge.at) + Vector3(edge.direction.x, 0, edge.direction.y) * 10.5
				await _capture("staircase", center + Vector3.UP * 4, 24)
				break


func _load(scenario: Dictionary, target: Vector3, radius: int, height: int) -> void:
	for child in _scene.get_children():
		child.free()
	var center := Chunk.coordinate(target)
	var chunks: Dictionary = {}
	var terrain = scenario["terrain"]
	var sample: Callable = terrain.column_sampler()
	for z in range(center.z - radius, center.z + radius + 1):
		for x in range(center.x - radius, center.x + radius + 1):
			for y in range(center.y - height, center.y + height + 1):
				var coordinate := Vector3i(x, y, z)
				if terrain.contains(coordinate):
					var patch: Dictionary = scenario["overlay"].patches.get(coordinate, {})
					chunks[coordinate] = Overlay.apply(terrain.generate(coordinate, sample, patch.get("reserved", {})), coordinate, patch)
	for coordinate: Vector3i in chunks:
		var neighbors: Dictionary = {}
		for side in Geometry.DIRECTIONS:
			if chunks.has(coordinate + side):
				neighbors[side] = chunks[coordinate + side]
		_scene.add_child(_renderer.build(coordinate, chunks[coordinate], neighbors, false))


func _capture(label: String, target: Vector3, extent: float) -> void:
	_camera.size = extent
	_camera.position = target + Vector3(0.44, 0.62 if label in ["portal", "airport", "camp-0", "dungeon-0"] else 1.10, -1.0) * extent
	if label.begins_with("coast-gate-"):
		_camera.position = target + Vector3(0.20, 0.82 if label != "coast-gate-grand" else 0.47, -1.0) * 36.0
	if label.begins_with("rooms"):
		_camera.position = target + Vector3(0.08, 1.0, 0.31) * extent
	_camera.look_at(target)
	for i in range(3):
		await process_frame
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image.save_png(OUT + label + ".png") != OK:
		quit(1)
	print("Captured ", label)
