extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Config = preload("res://shared/world_config.gd")
const Generator = preload("res://shared/voxel/biome_generator.gd")
const Renderer = preload("res://applications/client/chunk_renderer.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Motion = preload("res://applications/server/world/character_motion.gd")
const Passages = preload("res://shared/voxel/terrace_passages.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")

var _catalog: Dictionary


func _initialize() -> void:
	call_deferred("_run")


func _configuration() -> Dictionary:
	var config := Config.create("island-fixture", "Island fixture")
	config["generator"] = "floating"
	config["size"] = [64, 64, 64]
	config["biomes"] = ["biomes/forest-region.json"]
	config["islands"] = {"count": 1, "altitude": 28, "depth": 14, "relief": 8, "roughness": 0.18}
	return config


func _run() -> void:
	if not _test_long_passages():
		_fail("longitudinal ramp contract")
		return
	if not _test_passages():
		_fail("terrace passage contract")
		return
	_catalog = Chunk.catalog("res://content")
	if not await _test_traversal():
		_fail("native three-voxel terrace traversal")
		return
	if not await _test_long_traversal():
		_fail("native six-voxel longitudinal traversal")
		return
	var config := _configuration()
	var terrain := Terrain.new()
	var error := terrain.configure("res://content", config, "island-test", _catalog)
	if not error.is_empty():
		_fail(error)
		return
	var sampler := terrain.column_sampler()
	var spawn := terrain.spawn()
	if sampler.call(0, 0)["height"] != 0 or int(spawn.y) != 28:
		_fail("empty world corner and safe spawn")
		return
	var center: Dictionary = sampler.call(floori(spawn.x), floori(spawn.z))
	if center["bottom"] <= 0 or center["height"] - center["bottom"] < 6:
		_fail("floating underside")
		return
	var land := 0
	var void_columns := 0
	var minimum := 65536
	var maximum := 0
	for z in range(64):
		for x in range(64):
			var sample: Dictionary = sampler.call(x, z)
			if sample["height"] == 0:
				void_columns += 1
			else:
				land += 1
				if sample["bottom"] <= 0 or sample["bottom"] >= sample["height"]:
					_fail("column volume bounds")
					return
				if not sample.has("transition") and (int(sample["height"]) - 28) % 3 != 0:
					_fail("terrace height not on three-voxel grid")
					return
				minimum = mini(minimum, sample["height"])
				maximum = maxi(maximum, sample["height"])
	if land < 500 or void_columns < 500 or maximum <= minimum:
		_fail("land, void and global relief")
		return
	var bounds := AABB(Vector3.ZERO, Vector3(terrain.dimensions))
	# The reference generation must not read any shared passage decisions.
	# Independent chunk workers below use the bounded per-terrain cache.
	var cache := terrain._passages
	terrain._passages = null
	var full := Generator.generate_region(terrain.prepared, terrain.seed, terrain.dimensions, Vector3i.ZERO, bounds,
		terrain.column_sampler(), terrain.layout.spawn_reserved, terrain.transitions)
	terrain._passages = cache
	var chunks: Dictionary = {}
	var transitions := 0
	var prefab_cells := 0
	var volume := 0
	for y in range(3, -1, -1):
		for z in range(3, -1, -1):
			for x in range(3, -1, -1):
				var coordinate := Vector3i(x, y, z)
				var bytes := terrain.generate(coordinate)
				if bytes.size() != Chunk.BYTE_COUNT:
					_fail("chunk payload")
					return
				chunks[coordinate] = bytes
				for ly in range(16):
					for lz in range(16):
						for lx in range(16):
							var local := Vector3i(lx, ly, lz)
							var world_point := coordinate * 16 + local
							var code := Chunk.cell(bytes, local)
							var cell: Dictionary = full["cells"].get(world_point, {})
							var expected := 0 if cell.is_empty() else int(_catalog["codes"][cell["voxel"]]) + int(cell["orientation"])
							if code != expected:
								_fail("whole-world / independent chunk mismatch at " + str(world_point))
								return
							if code == 0:
								continue
							volume += 1
							if world_point.y == 0:
								_fail("solid base in the void")
								return
							if str(cell["voxel"]).ends_with("-slope.json") or str(cell["voxel"]).ends_with("-stair.json"):
								transitions += 1
							if str(cell["voxel"]).contains("wood") or str(cell["voxel"]).contains("leaf"):
								prefab_cells += 1
	if prefab_cells == 0 or volume != full["cells"].size():
		_fail("transition, prefab or volume coverage")
		return
	for coordinate in [Vector3i(0, 1, 0), Vector3i(2, 1, 2), Vector3i(3, 2, 3)]:
		if terrain.generate(coordinate) != chunks[coordinate]:
			_fail("repeat generation differs")
			return
	var other := Terrain.new()
	if not other.configure("res://content", config, "other-island-seed", _catalog).is_empty() or other.generate(Vector3i(2, 1, 2)) == chunks[Vector3i(2, 1, 2)]:
		_fail("seed variation")
		return
	var multi := config.duplicate(true)
	multi["islands"]["count"] = 3
	var group := Terrain.new()
	if not group.configure("res://content", multi, "island-test", _catalog).is_empty() or group.layout.centers.size() != 3:
		_fail("multiple islands")
		return
	var multiple := group.column_sampler()
	for island_center in group.layout.centers:
		if multiple.call(floori(island_center.x), floori(island_center.y))["height"] <= 0:
			_fail("missing island")
			return
	if multiple.call(32, 32)["height"] != 0:
		_fail("void between islands")
		return
	var invalid := config.duplicate(true)
	invalid["islands"]["depth"] = 100
	if Config.validate(invalid).is_empty():
		_fail("invalid volume configuration accepted")
		return
	print("FLOATING_WORLD_STATS land=%d void=%d height=%d..%d voxels=%d transitions=%d prefab_cells=%d" % [land, void_columns, minimum, maximum, volume, transitions, prefab_cells])
	if DisplayServer.get_name() != "headless":
		if not await _capture(chunks):
			return
	print("FLOATING_WORLD_TEST_PASSED")
	quit()


func _capture(chunks: Dictionary) -> bool:
	root.size = Vector2i(1280, 800)
	var scene := Node3D.new()
	root.add_child(scene)
	var renderer := Renderer.new()
	renderer.root = "res://content"
	renderer.references = _catalog["references"]
	if not renderer.configure().is_empty():
		_fail("renderer")
		return false
	var visual_triangles := 0
	var collision_triangles := 0
	for coordinate in chunks:
		var neighbors: Dictionary = {}
		for side in Geometry.DIRECTIONS:
			if chunks.has(coordinate + side):
				neighbors[side] = chunks[coordinate + side]
		var node := renderer.build(coordinate, chunks[coordinate], neighbors)
		if node == null:
			_fail("island chunk mesh")
			return false
		scene.add_child(node)
		visual_triangles += Renderer.triangle_count(node)
		collision_triangles += Renderer.triangle_count(node, true)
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
	camera.position = Vector3(92, 48, 104)
	camera.look_at(Vector3(32, 22, 32))
	camera.current = true
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 82.0
	var label := Label.new()
	root.add_child(label)
	label.position = Vector2(16, 16)
	label.text = "Generated island | %d visual / %d collision triangles" % [visual_triangles, collision_triangles]
	for layer in [1, 2]:
		camera.cull_mask = layer
		for i in range(2):
			await process_frame
			await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image == null or image.save_png("res://build/evidence/floating-island-" + ("normal" if layer == 1 else "colliders") + ".png") != OK:
			_fail("island capture")
			return false
	return true


func _fail(reason: String) -> void:
	push_error("Floating world: " + reason)
	quit(1)


# Explicit straight boundary crossing a chunk seam (x=16), with all four
# orientations checked independently. The procedural test above still checks
# exact byte equality across horizontal and vertical chunk boundaries.
func _test_long_passages() -> bool:
	for orientation in range(4):
		var direction: Vector2i = Passages.DIRECTIONS[orientation]
		for sign_value: int in [-1, 1]:
			var side := Vector2i(-direction.y, direction.x) * sign_value
			for rise: int in [6, 9, 15]:
				var start := Vector2i(18, 18) - direction * ((rise + 3) / 2)
				var base := func(x: int, z: int) -> Dictionary:
					var offset := Vector2i(x, z) - start
					return {"height": 30 + rise if offset.x * side.x + offset.y * side.y >= 1 else 30, "bottom": 20}
				var reserve := func(_x: int, _z: int) -> bool: return false
				var planner := Passages.new()
				planner.configure(base, reserve, "long-passage-test")
				var region := Rect2i(0, 0, 36, 36)
				var result := planner._long_candidate(start, orientation, side, region)
				if result.size() != (rise + 4) * 2 + 4:
					return false
				for distance in range(rise + 4):
					for lane in range(2):
						var p := start + direction * distance + side * lane
						var column: Dictionary = result[p]
						var height := 30 + clampi(distance - 1, 0, rise)
						if int(column["height"]) != height or not column["passage"]:
							return false
						if distance >= 2 and distance < rise + 2:
							if column.get("transition") != "slope" or int(column["orientation"]) != orientation:
								return false
						elif column.has("transition"):
							return false
				var blocked := func(x: int, z: int) -> bool: return Vector2i(x, z) == start + direction * 2
				planner.configure(base, blocked, "long-passage-test")
				if not planner._long_candidate(start, orientation, side, region).is_empty():
					return false
	var base := func(x: int, _z: int) -> Dictionary: return {"height": 30 if x < 18 else 39, "bottom": 20}
	var reserve := func(_x: int, _z: int) -> bool: return false
	var planner := Passages.new()
	planner.configure(base, reserve, "long-passage-test")
	var changes := 0
	for z in range(36):
		for x in range(36):
			var column := planner.sample(x, z)
			if column.has("transition"):
				changes += 1
				if int(column["orientation"]) not in [1, 3]:
					return false
	return changes == 18


func _test_passages() -> bool:
	for orientation in range(4):
		var direction: Vector2i = Passages.DIRECTIONS[orientation]
		var lateral := Vector2i(-direction.y, direction.x)
		var start := Vector2i(16, 16)
		var origin := Vector2i(12, 12)
		var base := func(x: int, z: int) -> Dictionary:
			var offset := Vector2i(x, z) - start
			var distance := offset.x * direction.x + offset.y * direction.y
			return {"height": 30 if distance <= 1 else 33, "bottom": 20}
		var reserve := func(_x: int, _z: int) -> bool: return false
		var planner := Passages.new()
		planner.configure(base, reserve, "passage-test")
		for stair in [false, true]:
			var result := planner._candidate(start, orientation, origin, stair)
			if result.size() != 10:
				return false
			for distance in range(5):
				for width in range(2):
					var cell: Dictionary = result[start + direction * distance + lateral * width]
					if not cell["passage"]:
						return false
					if distance in [0, 4]:
						if cell.has("transition"):
							return false
					else:
						if cell["height"] != 30 + distance or cell["orientation"] != orientation or cell["transition"] != ("stair" if stair else "slope"):
							return false
						var point := start + direction * distance + lateral * width
						var original: Dictionary = base.call(point.x, point.y)
						if original["height"] != (30 if distance == 1 else 33):
							return false
		var blocked := func(x: int, z: int) -> bool: return Vector2i(x, z) == start + direction
		planner.configure(base, blocked, "passage-test")
		if not planner._candidate(start, orientation, origin, false).is_empty():
			return false
	# An actual plan must retain the great majority of a straight cliff.
	var base := func(x: int, _z: int) -> Dictionary: return {"height": 30 if x < 16 else 33, "bottom": 20}
	var reserve := func(_x: int, _z: int) -> bool: return false
	var planner := Passages.new()
	planner.configure(base, reserve, "passage-test")
	var changes := 0
	for z in range(12, 24):
		for x in range(12, 24):
			var column := planner.sample(x, z)
			if column.has("transition"):
				changes += 1
	return changes == 6


func _test_traversal() -> bool:
	var base := func(x: int, _z: int) -> Dictionary: return {"height": 4 if x < 4 else 7, "bottom": 0}
	var reserve := func(_x: int, _z: int) -> bool: return false
	var planner := Passages.new()
	planner.configure(base, reserve, "native-course")
	var changes := planner._candidate(Vector2i(2, 2), 0, Vector2i.ZERO, false)
	changes.merge(planner._candidate(Vector2i(2, 8), 0, Vector2i.ZERO, true))
	if changes.size() != 20:
		return false
	var cells: Dictionary = {}
	var mapping := {"voxels/grass-block.json": ["voxels/grass-slope.json", "voxels/stone-stair.json"],
		"voxels/stone-block.json": ["voxels/stone-slope.json", "voxels/stone-stair.json"]}
	for z in range(12):
		for x in range(12):
			var sample: Dictionary = base.call(x, z)
			sample.merge(changes.get(Vector2i(x, z), {}), true)
			var height := int(sample["height"])
			for y in range(height):
				cells[Vector3i(x, y, z)] = {"voxel": "voxels/grass-block.json" if y == height - 1 else "voxels/stone-block.json", "orientation": 0}
			Generator._apply_transition(cells, Vector3i(x, height - 1, z), sample, mapping)
	var bytes := Chunk.encode(cells, _catalog["codes"])
	var geometry := Geometry.new()
	if bytes.size() != Chunk.BYTE_COUNT or not geometry.configure("res://content", _catalog["references"]).is_empty():
		return false
	var store := Store.new()
	store.geometry = geometry
	store.terrain.dimensions = Vector3i(16, 16, 16)
	store._publish(Vector3i.ZERO, bytes, Chunk.wire(bytes), geometry.faces(bytes))
	var motion := Motion.new()
	motion.attach(store.physics.space)
	await physics_frame
	await physics_frame
	var passed := true
	for z in [2.5, 8.5]:
		if not motion.place(Vector3(2.5, 4.05, z)):
			passed = false
			break
		for i in range(75):
			if motion.position.x >= 8.0:
				break
			await physics_frame
			motion.step(Vector2.RIGHT, false, 0.05)
		print("TERRACE_ASCENT z=%s position=%s" % [z, motion.position])
		if motion.position.x < 7.5 or absf(motion.position.y - 7.0) > 0.15:
			passed = false
			break
		for i in range(75):
			if motion.position.x <= 2.5:
				break
			await physics_frame
			motion.step(Vector2.LEFT, false, 0.05)
		for i in range(10):
			await physics_frame
			motion.step(Vector2.ZERO, false, 0.05)
		print("TERRACE_DESCENT z=%s position=%s" % [z, motion.position])
		if motion.position.x > 3.5 or absf(motion.position.y - 4.0) > 0.15:
			passed = false
			break
	if passed:
		passed = motion.place(Vector3(2.5, 4.05, 6.5))
		for i in range(20):
			await physics_frame
			motion.step(Vector2.RIGHT, false, 0.05)
		passed = passed and motion.position.x < 3.8 and absf(motion.position.y - 4.0) < 0.15
	motion.close()
	store.shutdown()
	if passed and DisplayServer.get_name() != "headless":
		passed = await _capture_terraces(bytes)
	return passed


func _test_long_traversal() -> bool:
	var base := func(x: int, _z: int) -> Dictionary: return {"height": 4 if x < 8 else 10, "bottom": 0}
	var reserve := func(_x: int, _z: int) -> bool: return false
	var planner := Passages.new()
	planner.configure(base, reserve, "native-long-course")
	var changes := planner._long_candidate(Vector2i(7, 2), 3, Vector2i.RIGHT, Rect2i(0, 0, 16, 16))
	if changes.size() != 24:
		return false
	var cells: Dictionary = {}
	var mapping := {"voxels/grass-block.json": ["voxels/grass-slope.json", "voxels/stone-stair.json"],
		"voxels/stone-block.json": ["voxels/stone-slope.json", "voxels/stone-stair.json"]}
	for z in range(16):
		for x in range(16):
			var sample: Dictionary = base.call(x, z)
			sample.merge(changes.get(Vector2i(x, z), {}), true)
			var height := int(sample["height"])
			for y in range(height):
				cells[Vector3i(x, y, z)] = {"voxel": "voxels/grass-block.json" if y == height - 1 else "voxels/stone-block.json", "orientation": 0}
			Generator._apply_transition(cells, Vector3i(x, height - 1, z), sample, mapping)
	var bytes := Chunk.encode(cells, _catalog["codes"])
	var geometry := Geometry.new()
	if bytes.size() != Chunk.BYTE_COUNT or not geometry.configure("res://content", _catalog["references"]).is_empty():
		return false
	var store := Store.new()
	store.geometry = geometry
	store.terrain.dimensions = Vector3i(16, 16, 16)
	store._publish(Vector3i.ZERO, bytes, Chunk.wire(bytes), geometry.faces(bytes))
	var motion := Motion.new()
	motion.attach(store.physics.space)
	await physics_frame
	await physics_frame
	var passed := motion.place(Vector3(6.5, 4.05, 2.8))
	# Approach the low landing from the side, climb along the cliff,
	# turn onto the upper terrace, and return along the same ramp.
	var targets: Array[Vector3] = [Vector3(7.7, 4, 2.8), Vector3(7.7, 10, 10.8), Vector3(10.2, 10, 10.8), Vector3(7.7, 10, 10.8), Vector3(7.7, 4, 2.8), Vector3(6.2, 4, 2.8)]
	for target in targets:
		if not passed:
			break
		passed = await _walk_to(motion, target)
		print("LONG_TERRACE target=%s position=%s" % [target, motion.position])
	motion.close()
	store.shutdown()
	if passed and DisplayServer.get_name() != "headless":
		passed = await _capture_terraces(bytes, "terrace-longitudinal", Vector3(8, 6, 8), 23.0)
	return passed


func _walk_to(motion: Motion, target: Vector3) -> bool:
	for i in range(160):
		var difference := Vector2(target.x - motion.position.x, target.z - motion.position.z)
		if difference.length() <= 0.12:
			break
		await physics_frame
		motion.step(difference.limit_length(0.5), false, 0.05)
	for i in range(10):
		await physics_frame
		motion.step(Vector2.ZERO, false, 0.05)
	return Vector2(target.x - motion.position.x, target.z - motion.position.z).length() <= 0.25 and absf(motion.position.y - target.y) <= 0.18


func _capture_terraces(bytes: PackedByteArray, name: String = "terrace-passages", target: Vector3 = Vector3(6, 4, 6), extent: float = 18.0) -> bool:
	root.size = Vector2i(1280, 800)
	var scene := Node3D.new()
	root.add_child(scene)
	var renderer := Renderer.new()
	renderer.root = "res://content"
	renderer.references = _catalog["references"]
	if not renderer.configure().is_empty():
		scene.queue_free()
		return false
	var node := renderer.build(Vector3i.ZERO, bytes)
	if node == null:
		scene.queue_free()
		return false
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
	camera.position = Vector3(-12, 16, 18)
	camera.look_at(target)
	camera.current = true
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = extent
	for layer in [1, 2]:
		camera.cull_mask = layer
		for i in range(2):
			await process_frame
			await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image == null or image.save_png("res://build/evidence/" + name + "-" + ("normal" if layer == 1 else "colliders") + ".png") != OK:
			scene.queue_free()
			return false
	scene.queue_free()
	await process_frame
	return true
