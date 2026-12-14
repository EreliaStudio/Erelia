extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Portal = preload("res://shared/voxel/portal_layout.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Config = preload("res://shared/world_config.gd")

const OUT := "res://build/portal-evidence/"
const REFERENCES := ["prefabs/world-portal.json", "prefabs/world-portal-wood.json", "prefabs/world-portal-grass.json"]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	root.size = Vector2i(1280, 800)
	var catalog := Chunk.catalog("res://content")
	var renderer := Renderer.new()
	renderer.root = "res://content"
	renderer.references = catalog["references"]
	if not renderer.configure().is_empty():
		_fail("renderer")
		return
	for reference: String in REFERENCES:
		var loaded := Prefab.load_file("res://content", reference)
		if loaded.has("error"):
			_fail(reference)
			return
		var prefab: Dictionary = loaded["data"]
		var terrain := Terrain.new()
		var config := Config.create("portal-capture", "Portal capture")
		config["size"] = [32, 32, 32]
		if not terrain.configure("res://content", config, "capture", catalog).is_empty():
			_fail("terrain")
			return
		var origin := Vector3i(16, 8, 16)
		var placements: Array[Dictionary] = [{"origin": origin}]
		var patches := Portal.patches(placements, prefab, catalog["codes"])
		var chunks: Dictionary = {}
		for y in range(2):
			for z in range(2):
				for x in range(2):
					var coordinate := Vector3i(x, y, z)
					chunks[coordinate] = Portal.apply(terrain.generate(coordinate), patches.get(coordinate, {}))
		var scene := Node3D.new()
		root.add_child(scene)
		for coordinate: Vector3i in chunks:
			var neighbors: Dictionary = {}
			for side in Geometry.DIRECTIONS:
				if chunks.has(coordinate + side):
					neighbors[side] = chunks[coordinate + side]
			var node := renderer.build(coordinate, chunks[coordinate], neighbors)
			if node == null:
				_fail("mesh")
				return
			scene.add_child(node)
		var environment := WorldEnvironment.new()
		environment.environment = Environment.new()
		environment.environment.background_mode = Environment.BG_COLOR
		environment.environment.background_color = Color("#99bad6")
		environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.environment.ambient_light_color = Color.WHITE
		environment.environment.ambient_light_energy = 0.65
		scene.add_child(environment)
		var sun := DirectionalLight3D.new()
		sun.layers = 3
		sun.light_cull_mask = 3
		sun.rotation_degrees = Vector3(-55, -35, 0)
		scene.add_child(sun)
		var camera := Camera3D.new()
		scene.add_child(camera)
		camera.current = true
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 13.0
		var center := Vector3(origin) + Vector3(0, 2.8, 0)
		var name := reference.get_file().get_basename()
		for view in ["front", "quarter", "colliders"]:
			camera.position = center + (Vector3(0, 3, -15) if view == "front" else Vector3(12, 9, -15))
			camera.look_at(center)
			camera.cull_mask = 2 if view == "colliders" else 1
			for i in range(2):
				await process_frame
				await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			if image == null or image.save_png(OUT + name + "-" + view + ".png") != OK:
				_fail("PNG " + name + " " + view)
				return
		scene.queue_free()
		await process_frame
	print("PORTAL_PREFAB_CAPTURES_PASSED")
	quit()


func _fail(reason: String) -> void:
	push_error("Portal prefab capture: " + reason)
	quit(1)
