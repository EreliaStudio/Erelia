extends RefCounted

const Prefab = preload("res://shared/voxel/prefab.gd")
const HALL_SIZE := Vector2i(64, 32)
const BUILDING_SIZE := Vector2i(32, 32)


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
	return true


# Search clockwise rectangular rings around the Hall's two grid cells.
# The Hall and all buildings retain their authored orientation.
# Occupied contains additional reserved rectangles; the Hall is checked
# separately. World bounds, not the natural island edge, limit placement.
# A zero-sized rectangle indicates no available parcel.
static func find_site(hall: Rect2i, occupied: Array[Rect2i], bounds: Rect2i, max_radius: int, street_width: int = 4) -> Rect2i:
	if hall.size != HALL_SIZE or not bounds.encloses(hall) or max_radius < 1 or street_width < 0 or street_width > 32:
		return Rect2i()
	var pitch := BUILDING_SIZE.x + street_width
	var limit := mini(max_radius, ceili(float(maxi(bounds.size.x, bounds.size.y)) / float(pitch)) + 2)
	for radius in range(1, limit + 1):
		for offset in _ring(radius):
			var parcel := Rect2i(hall.position + offset * pitch, BUILDING_SIZE)
			if not bounds.encloses(parcel):
				continue
			var reserved := parcel.grow(street_width)
			if reserved.intersects(hall):
				continue
			var available := true
			for other in occupied:
				if reserved.intersects(other):
					available = false
					break
			if available:
				return parcel
	return Rect2i()


static func _ring(radius: int) -> Array[Vector2i]:
	var points: Array[Vector2i] = []
	var left := -radius
	var right := radius + 1
	for x in range(left, right):
		points.append(Vector2i(x, -radius))
	for z in range(-radius, radius):
		points.append(Vector2i(right, z))
	for x in range(right, left, -1):
		points.append(Vector2i(x, radius))
	for z in range(radius, -radius, -1):
		points.append(Vector2i(left, z))
	return points
