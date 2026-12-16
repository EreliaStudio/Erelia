extends RefCounted

const Route = preload("res://shared/voxel/road_route.gd")


# Check the actual flat pads and ramp rows rather than just the presence
# of center coordinates in the serialized route graph.
static func route_geometry(route: Dictionary, columns: Dictionary) -> bool:
	var centers: Array = route["centers"]
	var width := int(route["width"])
	if centers.size() < 2 or width not in [3, 5]:
		return false
	var radius := width / 2
	for center: Vector2i in centers:
		if not columns.has(center):
			print("ROAD_GEOMETRY missing center ", center, " route=", route.get("id", ""))
			return false
		var height := int(columns[center]["height"])
		for z in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				if not _profile_matches(columns, center + Vector2i(x, z), height, -1):
					return false
	for index in range(1, centers.size()):
		var from: Vector2i = centers[index - 1]
		var to: Vector2i = centers[index]
		var delta := to - from
		if delta == Vector2i.ZERO or (delta.length_squared() > 2 and delta.x != 0 and delta.y != 0):
			return false
		var length := maxi(absi(delta.x), absi(delta.y))
		var height := int(columns[from]["height"])
		var difference := int(columns[to]["height"]) - height
		if length == 1:
			if difference != 0:
				return false
			continue
		var rise := absi(difference)
		if rise < 1 or rise > Route.MAX_RISE or length != rise + width:
			return false
		var direction := Vector2i(signi(delta.x), signi(delta.y))
		var side := Vector2i(-direction.y, direction.x)
		var sign := signi(difference)
		var orientation := Route.DIRECTIONS.find(direction if sign > 0 else -direction)
		for row in range(1, rise + 1):
			var top := maxi(height + sign * (row - 1), height + sign * row)
			for offset in range(-radius, radius + 1):
				var point := from + direction * (radius + row) + side * offset
				if not _profile_matches(columns, point, top, orientation):
					return false
	return true


static func _profile_matches(columns: Dictionary, point: Vector2i, height: int, orientation: int) -> bool:
	if not columns.has(point):
		print("ROAD_GEOMETRY missing column ", point, " expected height=", height, " orientation=", orientation)
		return false
	var profile: Dictionary = columns[point]
	if int(profile["height"]) != height or int(profile["orientation"]) != orientation:
		print("ROAD_GEOMETRY incompatible column ", point, " expected height=", height, " orientation=", orientation, " actual=", profile)
		return false
	return true
