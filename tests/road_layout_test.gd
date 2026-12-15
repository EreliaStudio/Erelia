extends SceneTree

const Roads = preload("res://shared/voxel/road_layout.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Config = preload("res://shared/world_config.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var size := Vector3i(128, 64, 128)
	var terrain := Terrain.new()
	var config := Config.create("road-fixture", "Road fixture")
	config["size"] = [128, 64, 128]
	var catalog := Chunk.catalog("res://content")
	if catalog.has("error") or not terrain.configure("res://content", config, "road-fixture", catalog).is_empty():
		_fail("flat terrain configuration")
		return
	var roads := Roads.new()
	if not roads.configure(size, terrain.column_sampler(false)).is_empty():
		_fail("flat layout")
		return
	var start := Vector2i(10, 10)
	var finish := Vector2i(110, 110)
	var route := roads.corridor(start, finish)
	if route.has("error") or route["centers"].is_empty() or roads.height_at(Vector2i.ZERO) != 8:
		_fail("flat corridor and sampled elevation")
		return
	var repeated := Roads.new()
	if not repeated.configure(size, terrain.column_sampler(false)).is_empty() or repeated.corridor(start, finish) != route:
		_fail("deterministic corridor")
		return
	if not roads.corridor(Vector2i(-1, 0), finish).has("error") or not roads.corridor(start, Vector2i(128, 20)).has("error"):
		_fail("out of world endpoints")
		return
	var islands := func(x: int, _z: int) -> Dictionary:
		return {"height": 0 if x >= 48 and x < 80 else 12, "bottom": 4}
	if not roads.configure(size, islands).is_empty() or roads.corridor(start, finish).get("error") != "road_corridor_not_found":
		_fail("disconnected sampled islands")
		return
	if not roads.corridor(start, Vector2i(60, 10)).has("error"):
		_fail("endpoint in void")
		return
	# A narrow pass through a sampled barrier must be preferred to void.
	var opening := func(x: int, z: int) -> Dictionary:
		return {"height": 0 if x >= 48 and x < 80 and (z < 48 or z >= 80) else 12, "bottom": 4}
	if not roads.configure(size, opening).is_empty():
		_fail("opening layout")
		return
	var crossing := roads.corridor(Vector2i(10, 10), Vector2i(110, 10))
	if crossing.has("error"):
		_fail("corridor through opening")
		return
	for point: Vector2i in crossing["centers"]:
		if point.x >= 48 and point.x < 80 and (point.y < 48 or point.y >= 80):
			_fail("corridor crosses sampled void")
			return
	var cliff := func(x: int, _z: int) -> Dictionary:
		return {"height": 8 if x < 64 else 50, "bottom": 0}
	if not roads.configure(size, cliff).is_empty() or not roads.corridor(start, finish).has("error"):
		_fail("implausible cliff crossing")
		return
	var large_size := Vector3i(4800, 256, 4800)
	var calls := [0]
	var large := func(x: int, z: int) -> Dictionary:
		calls[0] += 1
		return {"height": 40 + int(x / 160) + int(z / 160), "bottom": 1}
	if not roads.configure(large_size, large).is_empty() or roads.grid.x > Roads.MAX_AXIS_SAMPLES or roads.grid.y > Roads.MAX_AXIS_SAMPLES or calls[0] > 120000:
		_fail("bounded 300-chunk world metadata pass")
		return
	if roads.corridor(Vector2i(100, 100), Vector2i(4600, 4600)).has("error"):
		_fail("large world candidate")
		return
	var sampled_stride := roads.stride
	if roads.configure(Vector3i.ZERO, large).is_empty() or roads.height_at(Vector2i.ZERO) != 0 or not roads.corridor(start, finish).has("error"):
		_fail("invalid reconfiguration must clear prior graph")
		return
	print("ROAD_LAYOUT_TEST_PASSED samples=", calls[0], " stride=", sampled_stride)
	quit()


func _fail(reason: String) -> void:
	push_error("Road layout: " + reason)
	quit(1)
