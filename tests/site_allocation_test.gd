extends SceneTree

const Allocation = preload("res://shared/voxel/dungeon_allocation.gd")
const Search = preload("res://shared/voxel/site_search.gd")
const Composer = preload("res://shared/voxel/site_composer.gd")
const Sites = preload("res://shared/voxel/world_sites.gd")
const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Config = preload("res://shared/world_config.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")
const ROOT := "res://content"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if not _surface_search():
		_fail("surface search must find a contiguous footprint and respect competing reservations")
		return
	if not _height():
		_fail("occupied dungeon height")
		return
	if not _missing_sites():
		_fail("required surface sites must never be silently omitted")
		return
	if not _entrances():
		_fail("exterior footprint, trigger and free courtyard arrival")
		return
	if not _isolated():
		_fail("isolated dungeon geometry or extended world bounds")
		return
	print("SITE_ALLOCATION_TEST_PASSED")
	quit()


func _surface_search() -> bool:
	var domain := Rect2i(1, 2, 37, 9)
	var grid := Search.grid(domain, 333)
	var seen := {}
	for point in grid:
		if seen.has(point) or not domain.has_point(point):
			return false
		seen[point] = true
	if seen.size() != domain.get_area() or Search.grid(Rect2i(0, 0, 1, 100000), 73).size() != 73:
		return false
	# This is the only supported plateau. It is in the center, inside the
	# original seeded ring's inner radius, and includes the approach.
	var patch := Rect2i(61, 58, 7, 10)
	var sampler := func(x: int, z: int) -> Dictionary:
		return {"height": 20, "bottom": 8} if patch.has_point(Vector2i(x, z)) else {"height": 0, "bottom": 0}
	var site := _fixture(Vector2i(128, 128), sampler)
	var first := site._place("dungeon-0", 0, Rect2i(-3, -3, 7, 7), 7)
	if first.is_empty() or first.origin != Vector3i(64, 20, 64):
		return false
	if not site._place("dungeon-1", 0, Rect2i(-3, -3, 7, 7), 7).is_empty() or site.issues.is_empty():
		return false
	var other := _fixture(Vector2i(128, 128), sampler)
	if other._place("dungeon-0", 0, Rect2i(-3, -3, 7, 7), 7) != first:
		return false
	# A larger surface has many more level columns, but no contiguous
	# 7-column-wide footprint (every fourth column is a void).
	var fragmented := func(x: int, _z: int) -> Dictionary:
		return {"height": 20, "bottom": 8} if x % 4 != 0 else {"height": 0, "bottom": 0}
	var large := _fixture(Vector2i(256, 256), fragmented)
	return large._place("camp-0", 0, Rect2i(-4, -4, 8, 8), 7).is_empty() and not large.issues.is_empty()


func _fixture(size: Vector2i, sampler: Callable) -> Sites:
	var site := Sites.new()
	site._size = Vector3i(size.x, 64, size.y)
	site._centers.assign([Vector2(size) / 2.0])
	site._radii.assign([Vector2(size) * 0.35])
	site._seed = "surface-allocation"
	site._sample = sampler
	site._base = sampler
	return site


func _height() -> bool:
	var plan := {"occupied": {Vector3i(0, -1, 0): -1, Vector3i(0, 4, 0): 0}, "bounds": Rect2i(0, 0, 1, 1)}
	var fitting := Allocation.allocate(plan, 42, 16)
	return fitting.has("area") and fitting.height == 8 and Allocation.allocate(plan, 41, 16).has("error") and Allocation.CLEARANCE_CHUNKS == 15 and Allocation.CLEARANCE == 240 and Allocation.reservation(Rect2i(1, 2, 17, 15)) == Rect2i(-240, -240, 512, 512)


func _missing_sites() -> bool:
	var catalog := Chunk.catalog(ROOT)
	for camp in [true, false]:
		var config := Config.create("cramped-fixture", "Cramped fixture")
		config.size = [32, 128, 32]
		config.camps = 1 if camp else 0
		config.minor_dungeons = [] if camp else ["dungeons/ruins.json"]
		var terrain := Terrain.new()
		if not terrain.configure(ROOT, config, "cramped", catalog).is_empty():
			return false
		var error := terrain.assemble(ROOT, config, "", "", false)
		if not error.contains("camp-0" if camp else "dungeon-0") or not error.contains("footprint"):
			return false
	return true


func _entrances() -> bool:
	var composer := Composer.new(ROOT)
	for side: int in [32, 64]:
		var data := composer.asset("prefabs/dungeon-fort.json" if side == 32 else "prefabs/dungeon-castle.json")
		if not Composer.valid_entrance(data, side) or Composer.valid_entrance(data, side * 2):
			return false
		var blocked := data.duplicate(true)
		blocked.cells.append({"position": blocked.markers.arrival, "voxel": "voxels/stone-block.json", "orientation": 0})
		if Composer.valid_entrance(blocked, side):
			return false
		var missing := data.duplicate(true)
		missing.cells = missing.cells.filter(func(cell: Dictionary) -> bool: return cell.voxel != "voxels/portal.json")
		if Composer.valid_entrance(missing, side):
			return false
	var config := Config.create("castle-fixture", "Castle fixture")
	config.size = [80, 128, 96]
	config.grand_dungeon = "dungeons/citadel.json"
	var terrain := Terrain.new()
	if not terrain.configure(ROOT, config, "allocation", Chunk.catalog(ROOT)).is_empty():
		return false
	var error := terrain.assemble(ROOT, config, "", "", false)
	return error.contains("grand") and error.contains("footprint")


func _isolated() -> bool:
	var config := Config.create("allocation-fixture", "Allocation fixture")
	config.size = [192, 128, 160]
	config.camps = 1
	config.minor_dungeons = ["dungeons/ruins.json"]
	config.grand_dungeon = "dungeons/citadel.json"
	var catalog := Chunk.catalog(ROOT)
	var first := Terrain.new()
	var second := Terrain.new()
	for terrain: Terrain in [first, second]:
		var error := terrain.configure(ROOT, config, "allocation", catalog)
		if error.is_empty():
			error = terrain.assemble(ROOT, config, "", "", false)
		if not error.is_empty():
			print(error)
			return false
	if first.dimensions != Vector3i(192, 128, 160) or first.extent().x <= first.dimensions.x + Allocation.CLEARANCE:
		return false
	if first.exterior.sites.size() != 3 or first.exterior.sites != second.exterior.sites or first.exterior.links != second.exterior.links or first.extent() != second.extent():
		return false
	var overworld := Rect2i(0, 0, first.dimensions.x, first.dimensions.z)
	var previous: Array[Rect2i] = []
	for site in first.exterior.sites:
		if not overworld.encloses(site.footprint):
			return false
		if not site.has("interior"):
			continue
		var area: Rect2i = site.interior
		if Allocation.reservation(overworld).intersects(area) or site.interior_reservation != Allocation.reservation(area) or not first.exterior.reserved.has(site.interior_reservation):
			return false
		for other in previous:
			if Allocation.reservation(other).intersects(area):
				return false
		previous.append(area)
		var coord := Chunk.coordinate(Vector3(site.gate))
		if not first.contains(coord) or first._natural(coord, Callable(), {}) != Chunk.empty() or first.generate(coord) == Chunk.empty():
			return false
		if first.exterior.surface_patches.has(coord):
			return false
		if first.surface_at(site.gate.x, site.gate.z) != 0:
			return false
	# Check actual allocated voxels, not only the declared dungeon areas.
	for coordinate: Vector3i in first.exterior.patches:
		if first.exterior.surface_patches.has(coordinate):
			continue
		var patch: Dictionary = first.exterior.patches[coordinate]
		for index: int in patch:
			var local := Vector3i(index % Chunk.SIDE, index / (Chunk.SIDE * Chunk.SIDE), (index / Chunk.SIDE) % Chunk.SIDE)
			var point := coordinate * Chunk.SIDE + local
			var horizontal := Vector2i(point.x, point.z)
			if not previous.any(func(area: Rect2i) -> bool: return area.has_point(horizontal)) or point.y < 0 or point.y >= first.dimensions.y:
				return false
	var space := Chunk.coordinate(Vector3(first.dimensions.x + 64, 32, 32))
	return previous.size() == 2 and first.contains(space) and first.generate(space) == Chunk.empty()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
