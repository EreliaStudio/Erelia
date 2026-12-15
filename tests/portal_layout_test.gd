extends SceneTree

const Portal = preload("res://shared/voxel/portal_layout.gd")
const Prefab = preload("res://shared/voxel/prefab.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Config = preload("res://shared/world_config.gd")
const ApproachCases = preload("res://tests/portal_approach_cases.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var loaded := Prefab.load_file("res://content", Portal.DEFAULT_PREFAB)
	if loaded.has("error"):
		_fail(str(loaded["error"]))
		return
	var prefab: Dictionary = loaded["data"]
	var dimensions := Vector3i(128, 64, 128)
	var terrain := Terrain.new()
	var config := Config.create("portal-fixture", "Portal fixture")
	config["size"] = [128, 64, 128]
	var catalog := Chunk.catalog("res://content")
	if catalog.has("error") or not terrain.configure("res://content", config, "flat", catalog).is_empty():
		_fail("terrain configuration")
		return
	var sample := terrain.column_sampler()
	var reserved: Array[Rect2i] = [Rect2i(44, 44, 40, 40)]
	var first := Portal.plan(dimensions, "flat", sample, "", "world-2", prefab, reserved, 40.0)
	var middle := Portal.plan(dimensions, "flat", sample, "world-1", "world-3", prefab, reserved, 40.0)
	var last := Portal.plan(dimensions, "flat", sample, "world-2", "", prefab, reserved, 40.0)
	var single := Portal.plan(dimensions, "seed", sample, "", "", prefab, reserved, 40.0)
	if first.has("error") or middle.has("error") or last.has("error") or single.has("error"):
		_fail("portal layout failed")
		return
	if first["portals"].size() != 1 or middle["portals"].size() != 2 or last["portals"].size() != 1 or not single["portals"].is_empty():
		_fail("portal counts")
		return
	if first["portals"][0]["id"] != "forward" or first["portals"][0]["destination"] != "world-2" or last["portals"][0]["id"] != "backward" or middle["portals"][0]["destination"] != "world-1" or middle["portals"][1]["destination"] != "world-3":
		_fail("portal direction and destination")
		return
	if middle != Portal.plan(dimensions, "flat", sample, "world-1", "world-3", prefab, reserved, 40.0) or middle == Portal.plan(dimensions, "another-seed", sample, "world-1", "world-3", prefab, reserved, 40.0):
		_fail("determinism and seed variation")
		return
	var portals: Array[Dictionary] = middle["portals"]
	var left: Rect2i = portals[0]["footprint"]
	var right: Rect2i = portals[1]["footprint"]
	if left.grow(1).intersects(right) or left.intersects(reserved[0]) or right.intersects(reserved[0]):
		_fail("overlapping or reserved portal footprint")
		return
	var void_sample := func(_x: int, _z: int) -> Dictionary: return {"height": 0, "bottom": 0}
	if not Portal.plan(dimensions, "seed", void_sample, "", "world-2", prefab, reserved, 40.0).has("error"):
		_fail("void accepted")
		return
	var slope_sample := func(_x: int, _z: int) -> Dictionary: return {"height": 8, "bottom": 0, "transition": "slope"}
	if not Portal.plan(dimensions, "seed", slope_sample, "", "world-2", prefab, reserved, 40.0).has("error"):
		_fail("slope footprint accepted")
		return
	var no_space: Array[Rect2i] = [Rect2i(0, 0, 128, 128)]
	if not Portal.plan(dimensions, "seed", sample, "", "world-2", prefab, no_space, 40.0).has("error"):
		_fail("reserved terrain accepted")
		return
	# Explicit seam fixture spans four horizontal chunks and two vertical chunks.
	var seam: Array[Dictionary] = [{"origin": Vector3i(16, 16, 16)}]
	var edits := Portal.patches(seam, prefab, catalog["codes"])
	if edits.size() != 8:
		_fail("chunk seam patch count")
		return
	var generated: Dictionary = {}
	var coordinates := edits.keys()
	coordinates.reverse()
	for coordinate: Vector3i in coordinates:
		generated[coordinate] = Portal.apply(terrain.generate(coordinate), edits[coordinate])
	for cell in Prefab.placement(prefab, Vector3i(16, 16, 16), 0):
		var point := Prefab.coordinate(cell["position"])
		var coordinate := Chunk.coordinate(Vector3(point))
		if Chunk.cell(generated[coordinate], point - coordinate * Chunk.SIDE) != int(catalog["codes"][cell["voxel"]]) + int(cell["orientation"]):
			_fail("prefab cell mismatch across seams")
			return
	# All four rotations must preserve the authored arrival and the
	# trigger geometry, while reserving a supported external road landing.
	var patch := Portal.patches(portals, prefab, catalog["codes"])
	for portal in portals:
		var access: Vector2i = portal["access"]
		var footprint: Rect2i = portal["footprint"]
		var access_area: Rect2i = portal["access_area"]
		var pad := Rect2i(access - Vector2i(2, 2), Vector2i(5, 5))
		if footprint.intersects(pad) or not access_area.encloses(pad) or not access_area.encloses(footprint):
			_fail("external portal road landing")
			return
		var local := Prefab.coordinate(prefab["markers"]["arrival"]) - Prefab.coordinate(prefab["anchor"])
		var offset := Prefab.rotate(local, portal["turns"])
		if portal["arrival"] != Vector3(portal["origin"] + offset) + Vector3(0.5, 0, 0.5):
			_fail("rotated arrival marker")
			return
		for cell: Vector3i in portal["trigger_cells"]:
			var coordinate := Chunk.coordinate(Vector3(cell))
			var bytes := Portal.apply(terrain.generate(coordinate), patch.get(coordinate, {}))
			var code := Chunk.cell(bytes, cell - coordinate * Chunk.SIDE)
			if code != int(catalog["codes"][Portal.PORTAL_VOXEL]) + int(portal["turns"]):
				_fail("rotated trigger stamping")
				return
		var position: Vector3 = portal["arrival"]
		var feet := Vector3i(floori(position.x), floori(position.y), floori(position.z))
		for y in range(-1, 2):
			var point := feet + Vector3i(0, y, 0)
			var coordinate := Chunk.coordinate(Vector3(point))
			var bytes := Portal.apply(terrain.generate(coordinate), patch.get(coordinate, {}))
			var code := Chunk.cell(bytes, point - coordinate * Chunk.SIDE)
			if (y == -1 and code == 0) or (y >= 0 and code != 0):
				_fail("arrival support and clearance")
				return
	if not terrain.configure_portals("res://content", "world-1", "world-3", reserved, 40.0).is_empty() or terrain.portals != portals:
		_fail("shared terrain portal composition")
		return
	var plain := Terrain.new()
	if not plain.configure("res://content", config, "flat", catalog).is_empty():
		_fail("baseline terrain")
		return
	for coordinate: Vector3i in patch:
		var expected := Portal.apply(plain.generate(coordinate), patch[coordinate])
		if terrain.generate(coordinate) != expected or terrain.generate(coordinate) != expected:
			_fail("actual terrain chunk overlay determinism")
			return
	var floating := Config.create("floating-portals", "Floating portals")
	floating["size"] = [256, 96, 256]
	floating["generator"] = "floating"
	floating["biomes"] = ["biomes/forest-region.json"]
	floating["islands"] = {"count": 2, "altitude": 36, "depth": 20, "relief": 0, "roughness": 0.10}
	var island := Terrain.new()
	if not island.configure("res://content", floating, "floating-portals", catalog).is_empty():
		_fail("floating terrain configuration")
		return
	var initial := island.spawn()
	var clearing := Vector2i(floori(initial.x), floori(initial.z))
	var islands_reserved: Array[Rect2i] = [Rect2i(clearing - Vector2i(12, 12), Vector2i(24, 24))]
	var error := island.configure_portals("res://content", "world-1", "world-3", islands_reserved, 35.0)
	if not error.is_empty() or island.portals.size() != 2:
		_fail("floating portal placement: " + error)
		return
	for portal in island.portals:
		var arrival: Vector3 = portal["arrival"]
		var point := Vector3i(floori(arrival.x), floori(arrival.y), floori(arrival.z))
		var floor_point := point - Vector3i.UP
		var chunk := Chunk.coordinate(Vector3(floor_point))
		var expected_floor := 0
		for cell in Prefab.placement(portal["prefab"], portal["origin"], portal["turns"]):
			if Prefab.coordinate(cell["position"]) == floor_point and cell["voxel"] != Prefab.AIR:
				expected_floor = int(catalog["codes"][cell["voxel"]]) + int(cell["orientation"])
				break
		var actual_floor := Chunk.cell(island.generate(chunk), floor_point - chunk * Chunk.SIDE)
		if expected_floor == 0 or actual_floor != expected_floor:
			_fail("floating portal floor mismatch at %s: expected %d, got %d" % [floor_point, expected_floor, actual_floor])
			return
		var arrival_chunk := Chunk.coordinate(Vector3(point))
		if Chunk.cell(island.generate(arrival_chunk), point - arrival_chunk * Chunk.SIDE) != 0:
			_fail("floating portal arrival obstructed")
			return
	for portal in portals:
		if portal["trigger_cells"].size() != 15:
			_fail("portal trigger cell count")
			return
	var chosen := Prefab.load_file("res://content", "prefabs/world-portal-wood.json")
	if chosen.has("error"):
		_fail("alternate biome prefab")
		return
	var choose := func(_x: int, _z: int) -> Dictionary: return chosen["data"]
	var alternate := Portal.plan(dimensions, "flat", sample, "", "world-2", prefab, reserved, 40.0, Callable(), choose)
	if alternate.has("error") or alternate["portals"][0]["prefab"]["id"] != "world-portal-wood":
		_fail("site-specific portal prefab")
		return
	var local_sample := island.column_sampler(false)
	for portal in island.portals:
		var origin: Vector3i = portal["origin"]
		var dominant: String = local_sample.call(origin.x, origin.z)["dominant"]
		var expected_ref: String = island.prepared["graph"]["definitions"][dominant].get("portal_prefab", Portal.DEFAULT_PREFAB)
		if portal["prefab"]["id"] != expected_ref.get_file().get_basename():
			_fail("portal must use dominant local biome")
			return
	var invalid := prefab.duplicate(true)
	invalid["markers"]["arrival"] = [4, 1, 3]
	if Portal.validate_prefab(invalid).is_empty():
		_fail("arrival inside trigger accepted")
		return
	var tagged := prefab.duplicate(true)
	for cell: Dictionary in tagged["cells"]:
		if cell["voxel"] == Portal.PORTAL_VOXEL:
			cell["voxel"] = "voxels/custom-portal.json"
	var custom_triggers: Array[String] = ["voxels/custom-portal.json"]
	if not Portal.validate_prefab(tagged, custom_triggers).is_empty():
		_fail("custom tagged trigger voxel")
		return
	var approach_error := ApproachCases.run(prefab)
	if not approach_error.is_empty():
		_fail(approach_error)
		return
	print("PORTAL_LAYOUT_TEST_PASSED")
	quit()


func _fail(reason: String) -> void:
	push_error("Portal layout: " + reason)
	quit(1)
