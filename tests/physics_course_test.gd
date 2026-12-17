extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://applications/server/world/character_motion.gd")
const Observer = preload("res://applications/server/world/exploration_observer.gd")
const Registry = preload("res://applications/server/world/entity_registry.gd")
const Definition = preload("res://shared/entities/entity_definition.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Body = preload("res://shared/character_geometry.gd")

var _store := Store.new()
var _geometry := Geometry.new()
var _catalog: Dictionary
var _bytes := Chunk.empty()
var _motion := Motion.new()


func _initialize() -> void:
	call_deferred("_run")


func _put(bytes: PackedByteArray, point: Vector3i, reference: String, orientation: int = 0) -> PackedByteArray:
	var code: int = _catalog["codes"]["voxels/" + reference + ".json"] + orientation
	bytes.encode_u16(Chunk.index(point) * 2, code)
	return bytes


func _area_on_x(faces: PackedVector3Array, x: float) -> float:
	var area := 0.0
	for i in range(0, faces.size(), 3):
		if absf(faces[i].x - x) < 0.00001 and absf(faces[i+1].x - x) < 0.00001 and absf(faces[i+2].x - x) < 0.00001:
			area += (faces[i+1] - faces[i]).cross(faces[i+2] - faces[i]).length() * 0.5
	return area


func _occlusion() -> bool:
	var bytes := Chunk.empty()
	bytes = _put(bytes, Vector3i(0, 0, 0), "grass-block")
	bytes = _put(bytes, Vector3i(1, 0, 0), "grass-block")
	if _geometry.faces(bytes).size() != 36:
		return false
	bytes = _put(bytes, Vector3i(1, 0, 0), "stone-slab")
	if not is_equal_approx(_area_on_x(_geometry.faces(bytes), 1.0), 0.5):
		return false
	bytes = _put(bytes, Vector3i(1, 0, 0), "stone-slab", 4)
	if not is_equal_approx(_area_on_x(_geometry.faces(bytes), 1.0), 0.5):
		return false
	var west := _put(Chunk.empty(), Vector3i(15, 0, 0), "grass-block")
	var east := _put(Chunk.empty(), Vector3i.ZERO, "grass-block")
	if _geometry.faces(west).size() != 36 or _geometry.faces(west, {Vector3i.RIGHT: east}).size() != 30:
		return false
	east = _put(east, Vector3i.ZERO, "stone-slab")
	if not is_equal_approx(_area_on_x(_geometry.faces(west, {Vector3i.RIGHT: east}), 16.0), 0.5):
		return false
	var slope := Shape.load_file("res://content/shapes/slope.json")
	var shape: Dictionary = slope["data"].duplicate(true)
	shape["collision_shape"] = "shapes/cube.json"
	if not Shape.validate(shape).is_empty() or Shape.collision("res://content", shape).get("data", {}).get("id") != "cube":
		return false
	shape["collision_shape"] = "shapes/slope.json"
	return Shape.collision("res://content", shape).has("error")


func _run() -> void:
	_catalog = Chunk.catalog("res://content")
	var error := _geometry.configure("res://content", _catalog["references"])
	if not error.is_empty() or not _occlusion() or not _triangle_tests():
		_fail("occlusion / independent collision reference: " + error)
		return
	_store.geometry = _geometry
	_store.terrain.dimensions = Vector3i(16, 16, 16)
	_store.terrain.flat = true
	for x in range(16):
		for z in range(16):
			_bytes = _put(_bytes, Vector3i(x, 0, z), "grass-block")
	for z in range(2, 5):
		_bytes = _put(_bytes, Vector3i(4, 1, z), "grass-slope")
		_bytes = _put(_bytes, Vector3i(5, 1, z), "stone-block")
		_bytes = _put(_bytes, Vector3i(6, 1, z), "stone-block")
	for z in range(7, 10):
		_bytes = _put(_bytes, Vector3i(4, 1, z), "wood-stair")
		_bytes = _put(_bytes, Vector3i(5, 1, z), "stone-block")
		_bytes = _put(_bytes, Vector3i(6, 1, z), "stone-block")
	for z in range(12, 15):
		_bytes = _put(_bytes, Vector3i(4, 1, z), "stone-slab")
		_bytes = _put(_bytes, Vector3i(5, 1, z), "stone-slab")
		_bytes = _put(_bytes, Vector3i(6, 1, z), "stone-slab")
	for y in range(1, 4):
		for z in range(2, 5):
			_bytes = _put(_bytes, Vector3i(10, y, z), "stone-block")
	for x in range(11, 15):
		for z in range(7, 11):
			_bytes = _put(_bytes, Vector3i(x, 4, z), "wood-block")
	for y in range(1, 4):
		for z in range(7, 11):
			_bytes = _put(_bytes, Vector3i(14, y, z), "wood-block")
		for x in range(11, 14):
			_bytes = _put(_bytes, Vector3i(x, y, 10), "wood-block")
	_store._publish(Vector3i.ZERO, _bytes, Chunk.wire(_bytes), _geometry.faces(_bytes))
	_motion.attach(_store.physics.space)
	await physics_frame
	await physics_frame
	if not _motion.place(Vector3(2.5, 1.05, 3.5)):
		_fail("floor spawn")
		return
	for i in range(24):
		await physics_frame
		_motion.step(Vector2.RIGHT, false, 0.05)
	if _motion.position.x < 5.3 or absf(_motion.position.y - 2.0) > 0.12:
		_fail("45-degree slope: " + str(_motion.position))
		return
	var slope_position := _motion.position
	for i in range(24):
		await physics_frame
		_motion.step(Vector2.LEFT, false, 0.05)
	if _motion.position.x > 3.5 or absf(_motion.position.y - 1.0) > 0.12:
		_fail("slope descent: " + str(_motion.position))
		return
	if not _motion.place(Vector3(2.5, 1.05, 8.5)):
		_fail("stair spawn")
		return
	for i in range(20):
		await physics_frame
		_motion.step(Vector2.RIGHT, false, 0.05)
	if _motion.position.x < 5.3 or absf(_motion.position.y - 2.0) > 0.12:
		_fail("stair traversal: " + str(_motion.position))
		return
	var stair_position := _motion.position
	if not _motion.place(Vector3(2.5, 1.05, 13.5)):
		_fail("slab spawn")
		return
	for i in range(18):
		await physics_frame
		_motion.step(Vector2.RIGHT, false, 0.05)
	if _motion.position.x < 5.0 or absf(_motion.position.y - 1.5) > 0.12:
		_fail("half-block height: " + str(_motion.position))
		return
	var slab_position := _motion.position
	if not _motion.place(Vector3(8.5, 1.05, 3.5)):
		_fail("wall spawn")
		return
	for i in range(20):
		await physics_frame
		_motion.step(Vector2.RIGHT, false, 0.05)
	if _motion.position.x > 9.76:
		_fail("wall penetration: " + str(_motion.position))
		return
	var initial := _motion.position.y
	var peak := initial
	for i in range(24):
		await physics_frame
		_motion.step(Vector2.ZERO, i == 0, 0.05)
		peak = maxf(peak, _motion.position.y)
	if peak < initial + 0.6 or absf(_motion.position.y - initial) > 0.12:
		_fail("jump and landing")
		return
	var registry := Registry.new()
	var entity := registry.spawn(Definition.new("hero", Definition.HERO, "hero", "Hero"), "test", Vector3(8.5, 1.05, 8.5), "course-account", _store)
	var observer := Observer.new(entity)
	observer.reset("test", Vector3(8.5, 1.05, 8.5), _store)
	observer.motion.position = Vector3(15.6, 1.03, 5.5)
	observer.ready = true
	for i in range(40):
		await physics_frame
		observer.input(Vector2.RIGHT, false)
		observer.step(_store, 0.05)
		if not observer.ready:
			break
	if observer.ready or observer.position.distance_to(Vector3(8.5, 1.05, 8.5)) > 0.1:
		registry.close()
		_fail("void respawn")
		return
	registry.close()
	if DisplayServer.get_name() != "headless":
		if not await _capture([slope_position, stair_position, slab_position]):
			return
	_motion.close()
	_store.shutdown()
	print("PHYSICS_COURSE_PASSED")
	quit()


func _capture(positions: Array) -> bool:
	root.size = Vector2i(1280, 800)
	var scene := Node3D.new()
	root.add_child(scene)
	var renderer := Renderer.new()
	renderer.root = "res://content"
	renderer.references = _catalog["references"]
	if not renderer.configure().is_empty():
		_fail("course renderer")
		return false
	var terrain := renderer.build(Vector3i.ZERO, _bytes)
	if terrain == null:
		_fail("course render")
		return false
	scene.add_child(terrain)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color("#99bad6")
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.ambient_light_color = Color.WHITE
	world.environment.ambient_light_energy = 0.65
	scene.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.layers = 3
	sun.light_cull_mask = 3
	sun.rotation_degrees = Vector3(-55, -35, 0)
	scene.add_child(sun)
	var camera := Camera3D.new()
	scene.add_child(camera)
	camera.position = Vector3(20, 20, 24)
	camera.look_at(Vector3(8, 1, 8))
	camera.current = true
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 23.0
	for at in positions:
		for layer in [1, 2]:
			var avatar := MeshInstance3D.new()
			avatar.layers = layer
			avatar.mesh = Body.mesh()
			avatar.position = at + Body.CENTER
			var mat := StandardMaterial3D.new()
			mat.albedo_color = Color("#e8a24d")
			avatar.material_override = mat
			scene.add_child(avatar)
	for layer in [1, 2]:
		camera.cull_mask = layer
		var image := await _render_frame()
		if image == null or image.save_png("res://build/evidence/physics-course-" + ("normal" if layer == 1 else "colliders") + ".png") != OK:
			_fail("course screenshot")
			return false
	# Fixed camera and geometry: changing the actual scene light must change
	# the collider rendering. This catches accidental unshaded debug materials.
	camera.cull_mask = 2
	var lit := await _render_frame()
	var energy := sun.light_energy
	sun.light_energy = 0.0
	var ambient := await _render_frame()
	sun.light_energy = energy
	if lit == null or ambient == null or lit.get_size() != ambient.get_size():
		_fail("lighting comparison capture")
		return false
	var changed := 0
	var sampled := 0
	for y in range(0, lit.get_height(), 8):
		for x in range(0, lit.get_width(), 8):
			var before := lit.get_pixel(x, y)
			var after := ambient.get_pixel(x, y)
			if absf(before.r - after.r) + absf(before.g - after.g) + absf(before.b - after.b) > 0.09:
				changed += 1
			sampled += 1
	print("COLLIDER_LIGHTING changed_samples=%d total_samples=%d" % [changed, sampled])
	if changed < sampled * 0.01:
		_fail("collider surfaces do not respond to directional light")
		return false
	if ambient.save_png("res://build/evidence/physics-course-colliders-ambient-only.png") != OK:
		_fail("ambient-only screenshot")
		return false
	return true


func _render_frame() -> Image:
	for i in range(2):
		await process_frame
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _fail(reason: String) -> void:
	push_error("Physics course: " + reason)
	_motion.close()
	_store.shutdown()
	quit(1)


func _check_mesh(renderer: Renderer, label: String, bytes: PackedByteArray, expected: int, neighbors: Dictionary = {}) -> bool:
	var node := renderer.build(Vector3i.ZERO, bytes, neighbors)
	if node == null:
		push_error("Cannot build " + label)
		return false
	var visual := Renderer.triangle_count(node)
	var debug := Renderer.triangle_count(node, true)
	var collider := node.get_node_or_null("Collider")
	var physical := 0
	if collider != null:
		physical = int(collider.get_child(0).shape.get_faces().size() / 3)
	print("TRIANGLE_COUNT %s expected=%d visual=%d collider=%d debug=%d" % [label, expected, visual, physical, debug])
	node.free()
	return visual == expected and physical == expected and debug == expected


func _triangle_tests() -> bool:
	var renderer := Renderer.new()
	renderer.root = "res://content"
	renderer.references = _catalog["references"]
	if not renderer.configure().is_empty():
		return false
	if not _check_mesh(renderer, "empty", Chunk.empty(), 0):
		return false
	var one := _put(Chunk.empty(), Vector3i.ZERO, "grass-block")
	if not _check_mesh(renderer, "cube", one, 12):
		return false
	for orientation in range(8):
		if not _check_mesh(renderer, "slope_%d" % orientation, _put(Chunk.empty(), Vector3i.ZERO, "grass-slope", orientation), 8):
			return false
		if not _check_mesh(renderer, "stair_%d" % orientation, _put(Chunk.empty(), Vector3i.ZERO, "wood-stair", orientation), 20):
			return false
	var pair := _put(one.duplicate(), Vector3i.RIGHT, "grass-block")
	if not _check_mesh(renderer, "two_cubes", pair, 12):
		return false
	for orientation in [0, 4]:
		var slab := _put(one.duplicate(), Vector3i.RIGHT, "stone-slab", orientation)
		if not _check_mesh(renderer, "cube_slab_%d" % orientation, slab, 22):
			return false
	var west := _put(Chunk.empty(), Vector3i(15, 0, 0), "grass-block")
	if not _check_mesh(renderer, "boundary_without_neighbor", west, 12):
		return false
	if not _check_mesh(renderer, "boundary_with_neighbor", west, 10, {Vector3i.RIGHT: one}):
		return false
	if not _check_mesh(renderer, "boundary_after_unload", west, 12):
		return false
	var solid := Chunk.empty()
	for y in range(16):
		for z in range(16):
			for x in range(16):
				solid = _put(solid, Vector3i(x, y, z), "grass-block")
	if not _check_mesh(renderer, "solid_chunk", solid, 12):
		return false
	if not _check_mesh(renderer, "solid_chunk_neighbor", solid, 10, {Vector3i.RIGHT: solid}):
		return false
	var surrounded: Dictionary = {}
	for side in Geometry.DIRECTIONS:
		surrounded[side] = solid
	return _check_mesh(renderer, "fully_surrounded_chunk", solid, 0, surrounded)
