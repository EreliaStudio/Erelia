extends RefCounted

const Prefab = preload("res://shared/voxel/prefab.gd")
const HALL_SIZE := Vector2i(32, 32)
const BUILDING_SIZE := Vector2i(16, 16)


# X/Z parcel bounds are relative to the common centered prefab anchor.
# The prefab must already have passed Prefab.validate.
static func fits_prefab(parcel_size: Vector2i, prefab: Dictionary) -> bool:
	if parcel_size != HALL_SIZE and parcel_size != BUILDING_SIZE:
		return false
	var anchor := Prefab.coordinate(prefab["anchor"])
	var half := Vector2i(parcel_size.x >> 1, parcel_size.y >> 1)
	var bounds := Rect2i(-half, parcel_size)
	for cell in prefab["cells"]:
		var relative := Prefab.coordinate(cell["position"]) - anchor
		if not bounds.has_point(Vector2i(relative.x, relative.z)):
			return false
	for point in prefab.get("markers", {}).values():
		var relative := Prefab.coordinate(point) - anchor
		if not bounds.has_point(Vector2i(relative.x, relative.z)):
			return false
	return true


# Keep the central parcel inside finite world bounds.
static func hall_site(bounds: Rect2i, center: Vector2i) -> Rect2i:
	if bounds.size.x < HALL_SIZE.x or bounds.size.y < HALL_SIZE.y:
		return Rect2i()
	var half := Vector2i(HALL_SIZE.x >> 1, HALL_SIZE.y >> 1)
	return Rect2i((center - half).clamp(bounds.position, bounds.end - HALL_SIZE), HALL_SIZE)


# Grow from exposed building edges instead of scanning rings around the Hall.
# A caller can rank terrain preparation costs independently of placement.
static func find_site(hall: Rect2i, occupied: Array[Rect2i], bounds: Rect2i, street_width: int = 4, terrain_cost: Callable = Callable()) -> Rect2i:
	if hall.size != HALL_SIZE or not bounds.encloses(hall) or street_width < 0 or street_width > 32:
		return Rect2i()
	var existing: Array[Rect2i] = [hall]
	existing.append_array(occupied)
	var candidates: Dictionary = {}
	for parcel in existing:
		_frontier(parcel, street_width, candidates)
	var best := Rect2i()
	var best_score: Array[int] = []
	for position in candidates:
		var candidate := Rect2i(position, BUILDING_SIZE)
		if not bounds.encloses(candidate):
			continue
		var reserved := candidate.grow(street_width)
		var available := true
		var contact := 0
		for other in existing:
			if reserved.intersects(other):
				available = false
				break
			contact += _contact(candidate, other, street_width)
		if not available:
			continue
		var cost := int(terrain_cost.call(candidate)) if terrain_cost.is_valid() else 0
		if cost < 0:
			continue
		var offset := candidate.get_center() - hall.get_center()
		var distance := absi(offset.x) + absi(offset.y)
		var score: Array[int] = [cost, -contact, distance, candidate.position.y, candidate.position.x]
		if best_score.is_empty() or _better(score, best_score):
			best = candidate
			best_score = score
	return best


# The median of solid columns minimizes total cut and fill.
static func parcel_elevation(parcel: Rect2i, sample: Callable, fallback: int, step: int = 1) -> int:
	var heights: Array[int] = []
	for z in range(parcel.position.y, parcel.end.y, step):
		for x in range(parcel.position.x, parcel.end.x, step):
			var height := int(sample.call(x, z)["height"])
			if height > 0:
				heights.append(height)
	if heights.is_empty():
		return fallback
	heights.sort()
	return heights[heights.size() / 2]


# Keep room for the entrance apron and adjacent street. Sites are
# deterministic across town levels, including before airport activation.
static func intersects_road(parcel: Rect2i, roads: Dictionary) -> bool:
	for z in range(parcel.position.y, parcel.end.y):
		for x in range(parcel.position.x, parcel.end.x):
			if roads.has(Vector2i(x, z)):
				return true
	return false


static func parcel_cost(terrain: RefCounted, elevation: int, roads: Dictionary = {}) -> Callable:
	var clearances: Array[Rect2i] = []
	for site in terrain.exterior.sites:
		clearances.append(site["footprint"].grow(5))
	for portal in terrain.portals:
		var area: Rect2i = portal.get("access_area", portal["footprint"])
		clearances.append(area.grow(5))
	var approaches: Dictionary = terrain.portal_approach_columns
	var sample: Callable = terrain.column_sampler()
	return func(parcel: Rect2i) -> int:
		for clearance in clearances:
			if clearance.intersects(parcel):
				return -1
		var street_area := parcel.grow(3) if parcel.size == BUILDING_SIZE else parcel
		if intersects_road(parcel, roads) or intersects_road(street_area, approaches):
			return -1
		return preparation_cost(parcel, sample, elevation)


# Score local earthwork, not the difference from the Hall's altitude.
# Penalize cuts/fills exceeding one terrace, and strongly prefer solid land.
static func preparation_cost(parcel: Rect2i, sample: Callable, elevation: int) -> int:
	var level := parcel_elevation(parcel, sample, elevation, 2)
	var cost := 0
	for z in range(parcel.position.y, parcel.end.y, 2):
		for x in range(parcel.position.x, parcel.end.x, 2):
			var height := int(sample.call(x, z)["height"])
			var delta := absi(height - level)
			cost += 2048 if height <= 0 else delta + maxi(0, delta - 3) * 16
	return cost


# Allow partial alignment along long or short edges, retaining at least
# half a building width of contact. The grid is a local search policy only.
static func _frontier(parcel: Rect2i, gap: int, candidates: Dictionary) -> void:
	var side := BUILDING_SIZE.x
	var half := side >> 1
	for x in range(parcel.position.x - half, parcel.end.x - half + 1, half):
		candidates[Vector2i(x, parcel.position.y - gap - side)] = true
		candidates[Vector2i(x, parcel.end.y + gap)] = true
	for z in range(parcel.position.y - half, parcel.end.y - half + 1, half):
		candidates[Vector2i(parcel.position.x - gap - side, z)] = true
		candidates[Vector2i(parcel.end.x + gap, z)] = true


static func _contact(a: Rect2i, b: Rect2i, gap: int) -> int:
	if a.end.x + gap == b.position.x or b.end.x + gap == a.position.x:
		return maxi(0, mini(a.end.y, b.end.y) - maxi(a.position.y, b.position.y))
	if a.end.y + gap == b.position.y or b.end.y + gap == a.position.y:
		return maxi(0, mini(a.end.x, b.end.x) - maxi(a.position.x, b.position.x))
	return 0


static func _better(a: Array[int], b: Array[int]) -> bool:
	for i in range(a.size()):
		if a[i] != b[i]:
			return a[i] < b[i]
	return false
