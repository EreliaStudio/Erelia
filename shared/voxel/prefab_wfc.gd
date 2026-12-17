extends RefCounted

# Finite weighted WFC over a rectangular grid. Domains contain rotated
# variants; propagation checks both authored faces of every adjacent pair.
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN]
const BUDGET := 20000

var _size: Vector2i
var _variants: Array = []
var _required: Array = []
var _different := false
var _random := RandomNumberGenerator.new()
var _steps := 0


func solve(size: Vector2i, variants: Array, domains: Array, required: Array, different: bool, seed: String) -> Dictionary:
	_size = size
	_variants = variants
	_required = required
	_different = different
	_random.seed = seed.hash()
	_steps = 0
	var result := _search(domains.duplicate(true))
	if result.is_empty():
		return {"error": "WFC search budget exhausted." if _steps >= BUDGET else "Unsatisfiable prefab WFC definition."}
	var choices: Array[int] = []
	for domain in result:
		choices.append(domain[0])
	return {"choices": choices}


func _neighbor(index: int, direction: int) -> int:
	var point: Vector2i = Vector2i(index % _size.x, index / _size.x) + DIRECTIONS[direction]
	return point.y * _size.x + point.x if Rect2i(Vector2i.ZERO, _size).has_point(point) else -1


func _compatible(a: int, b: int, direction: int) -> bool:
	var left: Dictionary = _variants[a]
	var right: Dictionary = _variants[b]
	if _different and left.id == right.id:
		return false
	return left.faces[direction] == right.faces[(direction + 2) % 4]


func _propagate(domains: Array) -> bool:
	var changed := true
	while changed:
		changed = false
		for i in range(domains.size()):
			if domains[i].is_empty():
				return false
			for direction in range(4):
				var other := _neighbor(i, direction)
				if other < 0:
					continue
				var kept: Array = []
				for candidate: int in domains[i]:
					for neighbor: int in domains[other]:
						if _compatible(candidate, neighbor, direction):
							kept.append(candidate)
							break
				if kept.size() != domains[i].size():
					domains[i] = kept
					changed = true
		for id in _required:
			var possible: Array[int] = []
			for i in range(domains.size()):
				for candidate: int in domains[i]:
					if _variants[candidate].id == id:
						possible.append(i)
						break
			if possible.is_empty():
				return false
			if possible.size() == 1:
				var index := possible[0]
				var kept: Array = domains[index].filter(func(option: int) -> bool: return _variants[option].id == id)
				if kept.size() != domains[index].size():
					domains[index] = kept
					changed = true
	return true


func _search(domains: Array) -> Array:
	_steps += 1
	if _steps > BUDGET or not _propagate(domains):
		return []
	var chosen := -1
	var minimum := INF
	for i in range(domains.size()):
		if domains[i].size() <= 1:
			continue
		var sum := 0.0
		var weighted_log := 0.0
		for candidate: int in domains[i]:
			var weight: float = _variants[candidate].weight
			sum += weight
			weighted_log += weight * log(weight)
		var entropy := log(sum) - weighted_log / sum + _random.randf() * 0.000001
		if entropy < minimum:
			minimum = entropy
			chosen = i
	if chosen == -1:
		return domains
	var remaining: Array = domains[chosen].duplicate()
	while not remaining.is_empty() and _steps < BUDGET:
		var weights := PackedFloat32Array()
		for candidate: int in remaining:
			weights.append(_variants[candidate].weight)
		var index := _random.rand_weighted(weights)
		var next := domains.duplicate(true)
		next[chosen] = [remaining.pop_at(index)]
		var result := _search(next)
		if not result.is_empty():
			return result
	return []
