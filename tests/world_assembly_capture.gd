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
	root.size = Vector2i(1280, 800)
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
			var dungeon: Vector3 = terrain.exterior.links[0].arrival + Vector3(17, 0, 2)
			_load(scenario, dungeon, 2, 1)
			await _capture("rooms", dungeon, 35)
		else:
			_load(scenario, center, 4, 2)
			await _capture(stage, center, 90)
	print("WORLD_ASSEMBLY_CAPTURE_PASSED")
	quit()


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
	_camera.look_at(target)
	for i in range(3):
		await process_frame
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image.save_png(OUT + label + ".png") != OK:
		quit(1)
	print("Captured ", label)
