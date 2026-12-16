extends RefCounted

const Room = preload("res://shared/voxel/dungeon_room.gd")
# The playable camera clips at 150 voxels, with up to 18 voxels of
# camera offset. Keep an additional margin for the streaming boundary.
const CLEARANCE := 192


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
static func allocate(plan: Dictionary, height: int, eastern_edge: int) -> Dictionary:
	var y := elevation(plan, height)
	if y < 0:
		return {"error": "Insufficient vertical volume for the occupied dungeon units."}
	var footprint: Vector2i = plan.bounds.size * Room.SIDE
	var area := Rect2i(Vector2i(eastern_edge + CLEARANCE, CLEARANCE), footprint)
	return {"area": area, "height": y}
