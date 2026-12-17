extends RefCounted

# A completed branch can join the future exit road. Reveal the common
# approach only as far as the last active junction. Keep the final lane
# profiles so opening the exit never requires regrading existing paths.
static func before_exit(routes: Array[Dictionary], profiles: Dictionary, finish: Vector2i, active_accesses: Array[Vector2i] = []) -> Dictionary:
	var main := -1
	for i in range(routes.size()):
		if routes[i]["id"] == "forward":
			main = i
			break
	if main < 0:
		return profiles
	var centers: Array = routes[main]["centers"]
	if centers.front() == finish:
		centers.reverse()
	var last := -1
	# A completed site can already be on the planned main route. It needs
	# no duplicate branch, but its access must still become visible.
	for access in active_accesses:
		last = maxi(last, centers.find(access))
	for i in range(main + 1, routes.size()):
		var branch: Array = routes[i]["centers"]
		last = maxi(last, centers.find(branch.front()))
		last = maxi(last, centers.find(branch.back()))
	# A shared root alone is already covered by the connecting route.
	if last <= 0:
		routes.remove_at(main)
	else:
		centers.resize(last + 1)
		routes[main]["id"] = "junction"
	var visible: Dictionary = {}
	for route in routes:
		var radius := int(route["width"]) / 2
		var previous: Vector2i = route["centers"].front()
		for point: Vector2i in route["centers"]:
			# A flight omits its intermediate ramp rows from the center list.
			var lane := Rect2i(point, Vector2i.ONE)
			if previous.distance_squared_to(point) > 2:
				lane = lane.expand(previous)
			lane = lane.grow(radius)
			for z in range(lane.position.y, lane.end.y):
				for x in range(lane.position.x, lane.end.x):
					var cell := Vector2i(x, z)
					if profiles.has(cell):
						visible[cell] = profiles[cell]
			previous = point
	return visible
