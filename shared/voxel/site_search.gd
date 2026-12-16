extends RefCounted

# Visit every integer position when the domain fits the budget. Otherwise
# sample a rectangular grid across the whole domain, including both ends
# of each sampled axis. This is a bounded search, not a proof of absence.
static func grid(domain: Rect2i, budget: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not domain.has_area() or budget <= 0:
		return result
	var columns := mini(domain.size.x, maxi(1, floori(sqrt(float(budget) * domain.size.x / domain.size.y))))
	var rows := mini(domain.size.y, maxi(1, budget / columns))
	columns = mini(domain.size.x, budget / rows)
	for z in range(rows):
		for x in range(columns):
			result.append(domain.position + Vector2i(_offset(x, columns, domain.size.x), _offset(z, rows, domain.size.y)))
	return result


static func _offset(index: int, count: int, extent: int) -> int:
	return extent / 2 if count == 1 else roundi(float(index) * (extent - 1) / (count - 1))
