extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Navigation = preload("res://applications/server/world/navigation/navigation_service.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")

var store := Store.new()
var nav := Navigation.new()
var profile := Profile.new()
var chunks := {}
var code: int

func _initialize() -> void:
	call_deferred("_run")

func _put(point: Vector3i, override_code: int = -1) -> void:
	var coordinate := Chunk.coordinate(Vector3(point))
	var bytes: PackedByteArray = chunks[coordinate]
	bytes.encode_u16(Chunk.index(point - coordinate * Chunk.SIDE) * 2, code if override_code < 0 else override_code)
	chunks[coordinate] = bytes

func _fail(reason: String) -> void:
	push_error("NAV_MULTILEVEL: " + reason + " " + str(nav.stats()))
	nav.close()
	store.shutdown()
	quit(1)

func _query(from: Vector3, to: Vector3, generation: int) -> Dictionary:
	var id := nav.request_path("levels", profile, from, to, "actor", generation)
	var deadline := Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < deadline:
		nav.service(Time.get_ticks_usec() + 2000)
		var answer: Variant = nav.poll(id)
		if answer != null:
			return answer
		await process_frame
	return {}

func _run() -> void:
	var catalog := Chunk.catalog("res://content")
	code = catalog.codes["voxels/stone-block.json"]
	store.geometry = Geometry.new()
	if not store.geometry.configure("res://content", catalog.references).is_empty():
		_fail("catalog")
		return
	store.terrain.dimensions = Vector3i(32, 32, 32)
	for y in range(2):
		for z in range(2):
			for x in range(2):
				chunks[Vector3i(x, y, z)] = Chunk.empty()
	# Two stacked walkable decks with X and Z seams, higher deck crosses
	# the vertical chunk boundary via a one-block ramp.
	for x in range(12, 21):
		for z in range(12, 21):
			_put(Vector3i(x, 0, z))
			_put(Vector3i(x, 15, z))
			if x == 16:
				_put(Vector3i(x, 16, z), catalog.codes["voxels/grass-slope.json"])
			elif x > 16:
				_put(Vector3i(x, 16, z))
	# Disconnected balcony of the same height as the upper deck.
	for x in range(24, 28):
		for z in range(16, 20):
			_put(Vector3i(x, 16, z))
	for coordinate in chunks:
		var neighbors := {}
		for side in Geometry.DIRECTIONS:
			if chunks.has(coordinate + side):
				neighbors[side] = chunks[coordinate + side]
		var bytes: PackedByteArray = chunks[coordinate]
		store._publish(coordinate, bytes, Chunk.wire(bytes), store.geometry.faces(bytes, neighbors))
	await physics_frame
	await physics_frame
	nav.attach_region("levels", store)
	var ground_from := Vector3(14.5, 1.003, 14.5)
	var ground_to := Vector3(18.5, 1.003, 18.5)
	var upper_from := Vector3(14.5, 16.003, 14.5)
	var upper_to := Vector3(18.5, 17.003, 18.5)
	var ground := await _query(ground_from, ground_to, 1)
	if ground.get("status") != "ready":
		_fail("lower X/Z seam " + str(ground))
		return
	var upper := await _query(upper_from, upper_to, 2)
	if upper.get("status") != "ready":
		_fail("upper X/Y/Z seam " + str(upper))
		return
	var reverse := await _query(upper_to, upper_from, 3)
	if reverse.get("status") != "ready":
		_fail("upper reverse seam " + str(reverse))
		return
	var separated := await _query(ground_from, upper_to, 4)
	if separated.get("status") != "unreachable":
		_fail("stacked floor connected " + str(separated))
		return
	var gap := await _query(upper_to, Vector3(25.5, 17.003, 17.5), 5)
	if gap.get("status") != "unreachable":
		_fail("unsupported gap connected " + str(gap))
		return
	print("NAVIGATION_MULTILEVEL_METRICS ", JSON.stringify(nav.stats()))
	nav.close()
	store.shutdown()
	print("NAVIGATION_MULTILEVEL_PASSED")
	quit()
