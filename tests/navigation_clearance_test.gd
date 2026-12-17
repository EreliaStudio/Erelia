extends SceneTree

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Store = preload("res://applications/server/world/chunk_store.gd")
const Candidates = preload("res://shared/navigation/voxel_surface_candidates.gd")
const Probe = preload("res://shared/navigation/surface_probe.gd")
const Profile = preload("res://shared/navigation/navigation_profile.gd")

func _initialize() -> void:
	call_deferred("_run")

func _put(bytes: PackedByteArray, codes: Dictionary, pos: Vector3i, voxel: String, orientation: int = 0) -> void:
	bytes.encode_u16(Chunk.index(pos) * 2, int(codes["voxels/" + voxel + ".json"]) + orientation)

func _alias_fixture() -> bool:
	var folder := "user://nav-alias-%d" % Time.get_ticks_usec()
	var absolute := ProjectSettings.globalize_path(folder)
	DirAccess.make_dir_recursive_absolute(absolute.path_join("shapes"))
	DirAccess.make_dir_recursive_absolute(absolute.path_join("voxels"))
	var visual: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://content/shapes/slope.json"))
	visual.id = "nav-alias"
	visual.collision_shape = "shapes/cube.json"
	var voxel: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://content/voxels/grass-slope.json"))
	voxel.id = "nav-alias"
	voxel.shape = "shapes/nav-alias.json"
	var files := {"shapes/nav-alias.json": JSON.stringify(visual), "shapes/cube.json": FileAccess.get_file_as_string("res://content/shapes/cube.json"), "voxels/nav-alias.json": JSON.stringify(voxel)}
	for name in files:
		var file := FileAccess.open(folder.path_join(name), FileAccess.WRITE)
		if file == null:
			return false
		file.store_string(files[name])
		file.close()
	var geometry := Geometry.new()
	var success := geometry.configure(folder, ["voxels/nav-alias.json"]).is_empty()
	if success:
		for orientation in range(8):
			var bytes := Chunk.empty()
			bytes.encode_u16(Chunk.index(Vector3i(2, 0, 3)) * 2, 1 + orientation)
			var points := Candidates.extract(geometry.faces(bytes), Vector3i.ZERO)
			if points != PackedVector3Array([Vector3(2.5, 1, 3.5)]):
				success = false
	for name in files:
		DirAccess.remove_absolute(absolute.path_join(name))
	DirAccess.remove_absolute(absolute.path_join("shapes"))
	DirAccess.remove_absolute(absolute.path_join("voxels"))
	DirAccess.remove_absolute(absolute)
	return success


func _run() -> void:
	var catalog := Chunk.catalog("res://content")
	var codes: Dictionary = catalog.codes
	var geo := Geometry.new()
	if not geo.configure("res://content", catalog.references).is_empty():
		quit(1)
		return
	var store := Store.new()
	var bytes := Chunk.empty()
	for x in range(16):
		for z in range(16):
			_put(bytes, codes, Vector3i(x, 0, z), "grass-block")
	for i in range(8):
		var x := 1 + (i % 4) * 3
		var z := 2 + (i / 4) * 4
		_put(bytes, codes, Vector3i(x, 1, z), "grass-slope", i)
		_put(bytes, codes, Vector3i(x, 1, z + 1), "wood-stair", i)
	# Seam, wall, and a low ceiling.
	for y in range(1, 4):
		_put(bytes, codes, Vector3i(11, y, 13), "stone-block")
	_put(bytes, codes, Vector3i(8, 2, 13), "wood-block")
	var east := Chunk.empty()
	for x in range(3):
		for z in range(16):
			_put(east, codes, Vector3i(x, 0, z), "world-road-packed")
	var faces := geo.faces(bytes, {Vector3i.RIGHT: east})
	var east_faces := geo.faces(east, {Vector3i.LEFT: bytes})
	store._publish(Vector3i.ZERO, bytes, Chunk.wire(bytes), faces)
	store._publish(Vector3i.RIGHT, east, Chunk.wire(east), east_faces)
	await physics_frame
	await physics_frame
	var probe := Probe.new(store.physics.space, Profile.new(), func(_at: Vector3) -> bool: return true)
	var small := Probe.new(store.physics.space, Profile.new(0.20, 0.8), func(_at: Vector3) -> bool: return true)
	var candidates := Candidates.extract(faces, Vector3i.ZERO, 0.5)
	var success := _alias_fixture()
	if not success:
		push_error("Collision alias did not replace visual slope geometry")
	for i in range(8):
		for dz in range(2):
			var x := 1 + (i % 4) * 3
			var z := 2 + (i / 4) * 4 + dz
			var count := 0
			for point in candidates:
				if floori(point.x) == x and floori(point.z) == z and point.y > 1.01 and probe.stand(point) != null:
					count += 1
			if count == 0:
				push_error("No supported orientation %d shape %d" % [i, dz])
				success = false
	var a: Variant = probe.stand(Vector3(15.5, 1, 13.5))
	var b: Variant = probe.stand(Vector3(16.5, 1, 13.5))
	if a == null or b == null or not probe.walk(a, b) or not probe.walk(b, a):
		push_error("X seam bidirectional")
		success = false
	if probe.stand(Vector3(8.5, 1, 13.5)) != null or small.stand(Vector3(8.5, 1, 13.5)) == null:
		push_error("profile clearance")
		success = false
	if probe.walk(Vector3(10.5, 1.003, 13.5), Vector3(11.5, 1.003, 13.5)) or probe.walk(Vector3(18.5, 1.003, 13.5), Vector3(19.5, 1.003, 13.5)):
		push_error("wall or void accepted")
		success = false
	# A vertical downward action is independent from walking.
	if not probe.downward_shaft(Vector3(14.5, 5, 13.5), Vector3(14.5, 1.003, 13.5), 8) or probe.downward_shaft(Vector3(14.5, 1, 13.5), Vector3(14.5, 5, 13.5), 8) or probe.walk(Vector3(14.5, 5, 13.5), Vector3(14.5, 1, 13.5)):
		push_error("directed shaft action")
		success = false
	probe.close()
	small.close()
	store.shutdown()
	if success:
		print("NAVIGATION_CLEARANCE_PASSED")
	quit(0 if success else 1)
