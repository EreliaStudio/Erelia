extends RefCounted

# Worker-private bounded hierarchical search. Weak local components provide
# a conservative coarse graph; directed seams and fine edges determine actual
# reachability. No PhysicsServer or scene objects.
const MAX_EXPANSIONS := 8192
const MAX_POINTS := 512
const MAX_SEARCH_NODES := 8192

static func _root(parents: Dictionary, start: Vector3i) -> Vector3i:
	var id := start
	while parents[id] != id:
		var next: Vector3i = parents[id]
		parents[id] = parents[next]
		id = next
	return id

static func _closest(nodes: Dictionary, at: Vector3) -> Variant:
	var best: Variant = null
	var distance := INF
	for id in nodes:
		var d: float = nodes[id].distance_squared_to(at)
		if d < distance or (d == distance and (best == null or id < best)):
			best = id
			distance = d
	return best

static func _before(a: Array, b: Array) -> bool:
	return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1])

static func _push(heap: Array, item: Array) -> void:
	heap.append(item)
	var index := heap.size() - 1
	while index > 0:
		var parent := (index - 1) / 2
		if not _before(heap[index], heap[parent]):
			break
		var swap: Array = heap[parent]
		heap[parent] = heap[index]
		heap[index] = swap
		index = parent

static func _pop(heap: Array) -> Array:
	var result: Array = heap[0]
	var last: Array = heap.pop_back()
	if heap.is_empty():
		return result
	heap[0] = last
	var index := 0
	while index * 2 + 1 < heap.size():
		var child := index * 2 + 1
		if child + 1 < heap.size() and _before(heap[child + 1], heap[child]):
			child += 1
		if not _before(heap[child], heap[index]):
			break
		var swap: Array = heap[child]
		heap[child] = heap[index]
		heap[index] = swap
		index = child
	return result

static func run(tiles: Array, from: Vector3, to: Vector3, complete_scope: bool, max_expansions: int = MAX_EXPANSIONS) -> Dictionary:
	var nodes: Dictionary = {}
	var edges: Dictionary = {}
	var owners: Dictionary = {}
	var parents: Dictionary = {}
	for tile in tiles:
		for id in tile.nodes:
			nodes[id] = tile.nodes[id]
			edges[id] = tile.edges[id]
			owners[id] = tile.coordinate
			parents[id] = id
			if nodes.size() > MAX_SEARCH_NODES:
				return {"status": "waiting", "reason": "search_node_cap", "points": PackedVector3Array(), "expanded": 0}
	if nodes.is_empty():
		return {"status": "unreachable" if complete_scope else "waiting", "points": PackedVector3Array(), "expanded": 0}
	var source: Vector3i = _closest(nodes, from)
	var goal: Vector3i = _closest(nodes, to)
	if nodes[source].distance_to(from) > 1.0:
		return {"status": "waiting", "reason": "no_nearby_source", "points": PackedVector3Array(), "expanded": 0}
	var goal_near: bool = nodes[goal].distance_to(to) <= 0.8 and absf(nodes[goal].y - to.y) <= 0.4
	# Local weak components. Union without claiming directed connectivity.
	for id in nodes:
		for other in edges[id]:
			if nodes.has(other) and owners[id] == owners[other]:
				var a := _root(parents, id)
				var b := _root(parents, other)
				if a != b:
					parents[b] = a
	# Reverse coarse graph gives all components that may reach the goal.
	var reverse: Dictionary = {}
	for id in nodes:
		for other in edges[id]:
			if not nodes.has(other):
				continue
			var a := _root(parents, id)
			var b := _root(parents, other)
			if a != b:
				if not reverse.has(b):
					reverse[b] = {}
				reverse[b][a] = true
	var root_goal := _root(parents, goal)
	var eligible := {root_goal: true}
	var coarse: Array = [root_goal]
	var cursor := 0
	while cursor < coarse.size():
		var c: Vector3i = coarse[cursor]
		cursor += 1
		for previous in reverse.get(c, {}):
			if not eligible.has(previous):
				eligible[previous] = true
				coarse.append(previous)
	var coarse_possible: bool = eligible.has(_root(parents, source))
	if not coarse_possible and complete_scope and goal_near:
		return {"status": "unreachable", "points": PackedVector3Array(), "expanded": 0}
	var scores := {source: 0.0}
	var previous: Dictionary = {}
	var open: Array = []
	_push(open, [nodes[source].distance_to(to), source, 0.0])
	var expanded := 0
	var best := source
	var best_distance: float = nodes[source].distance_squared_to(to)
	while not open.is_empty() and expanded < clampi(max_expansions, 1, MAX_EXPANSIONS):
		var entry := _pop(open)
		var id: Vector3i = entry[1]
		if entry[2] != scores[id]:
			continue
		expanded += 1
		var remaining: float = nodes[id].distance_squared_to(to)
		if remaining < best_distance or (remaining == best_distance and id < best):
			best = id
			best_distance = remaining
		if id == goal and goal_near:
			best = id
			break
		for other in edges[id]:
			if not nodes.has(other):
				continue
			if coarse_possible and not eligible.has(_root(parents, other)):
				continue
			var score: float = scores[id] + nodes[id].distance_to(nodes[other])
			if score < scores.get(other, INF):
				scores[other] = score
				previous[other] = id
				_push(open, [score + nodes[other].distance_to(to), other, score])
	var reached := best == goal and goal_near
	if not reached and open.is_empty() and complete_scope:
		return {"status": "unreachable", "points": PackedVector3Array(), "expanded": expanded}
	var ids: Array[Vector3i] = [best]
	while previous.has(ids[-1]):
		ids.append(previous[ids[-1]])
	ids.reverse()
	if ids.size() > MAX_POINTS:
		ids.resize(MAX_POINTS)
		reached = false
	var points := PackedVector3Array()
	var used := {}
	for id in ids:
		points.append(nodes[id])
		used[owners[id]] = true
	return {"used_tiles": used.keys(), "status": "ready" if reached else "partial", "points": points, "expanded": expanded, "cost": scores[ids[-1]], "components_to_goal": eligible.size()}
