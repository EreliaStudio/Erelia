extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")
const Chunk = preload("res://shared/voxel/chunk.gd")

# Reserve a permanent border in whole chunks, independently of World size.
const CLEARANCE_CHUNKS := 15
const CLEARANCE := CLEARANCE_CHUNKS * Chunk.SIDE


# The occupied units include all rooms, both levels of stairs, corridors
# and intermediate shaft cells. Preserve the previous mid-height anchor
# when it fits; a tall dungeon can instead use the full available height.
static func elevation(plan: Dictionary, height: int) -> int:
	var lowest := 0
	var highest := 0
	for unit: Vector3i in plan.occupied:
		lowest = mini(lowest, unit.y)
		highest = maxi(highest, unit.y)
	var minimum := 1 - lowest * Room.SIDE
	var maximum := height + 1 - (highest + 1) * Room.SIDE
	return -1 if maximum < minimum else clampi(height / 2, minimum, maximum)


# Allocate a separate strip east of the entire configured overworld.
# Coordinates advance by each actual footprint and a fixed empty gap,
# regardless of island count, shape, or the configured surface area.
# No terrain is generated in this additional address space.
# Include partially occupied chunks before reserving the surrounding border.
# Neighboring reservations may share the same empty border, but no occupied
# footprint may intersect another site's reservation.
static func reservation(area: Rect2i) -> Rect2i:
	var start := Vector2i(floori(float(area.position.x) / Chunk.SIDE), floori(float(area.position.y) / Chunk.SIDE)) * Chunk.SIDE
	var end := Vector2i(ceili(float(area.end.x) / Chunk.SIDE), ceili(float(area.end.y) / Chunk.SIDE)) * Chunk.SIDE
	return Rect2i(start, end - start).grow(CLEARANCE)


static func allocate(plan: Dictionary, height: int, eastern_edge: int) -> Dictionary:
	var y := elevation(plan, height)
	if y < 0:
		return {"error": "Insufficient vertical volume for the occupied dungeon units."}
	var footprint: Vector2i = plan.bounds.size * Room.SIDE
	var east := ceili(float(eastern_edge) / Chunk.SIDE) * Chunk.SIDE
	var area := Rect2i(Vector2i(east + CLEARANCE, CLEARANCE), footprint)
	return {"area": area, "height": y, "reservation": reservation(area)}
