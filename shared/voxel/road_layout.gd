extends RefCounted

# A bounded first pass over natural column metadata, before voxel chunks
# exist. Its graph proposes corridors, not constructed or walkable roads.
# The later detailed planner must check every column and road-width lane.
const MAX_AXIS_SAMPLES := 128
const MIN_STRIDE := 4
const MAX_EARTHWORK := 3
const DIRECTIONS := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]

var dimensions: Vector2i
var stride: int
var grid: Vector2i
var heights := PackedInt32Array()
# Use horizontal distance plus absolute elevation change in either direction.
# AStar2D's Euclidean estimate remains a lower bound for these costs.
class TerrainGraph extends AStar2D:
	var elevations := PackedInt32Array()

	func _compute_cost(from: int, to: int) -> float:
		return get_point_position(from).distance_to(get_point_position(to)) + 5.0 * absi(elevations[to] - elevations[from])


var _graph := TerrainGraph.new()


func configure(size: Vector3i, sample: Callable) -> String:
	_graph.clear()
	heights.clear()
	stride = 0
	grid = Vector2i.ZERO
	dimensions = Vector2i(size.x, size.z)
	if size.x <= 0 or size.y <= 0 or size.z <= 0 or not sample.is_valid():
		return "Invalid road terrain dimensions or sampler."
	stride = maxi(MIN_STRIDE, ceili(float(maxi(size.x, size.z)) / MAX_AXIS_SAMPLES))
	grid = Vector2i(ceili(float(size.x) / stride), ceili(float(size.z) / stride))
	heights.resize(grid.x * grid.y)
	for z in range(grid.y):
		for x in range(grid.x):
			var cell := Vector2i(x, z)
			heights[_index(cell)] = _height(sample, center(cell), size.y)
	# Weights prefer quiet contours over highly varying neighborhoods.
	# A fixed row-major insertion and edge order make ties repeatable.
	_graph.elevations = heights
	for z in range(grid.y):
		for x in range(grid.x):
			var cell := Vector2i(x, z)
			var height := height_at(cell)
			if height <= 0:
				continue
			var variation := 0.0
			for direction: Vector2i in DIRECTIONS:
				var adjacent := height_at(cell + direction)
				if adjacent > 0:
					variation += absf(float(adjacent - height))
			_graph.add_point(_index(cell), Vector2(center(cell)), 1.0 + variation / (4.0 * stride))
	for z in range(grid.y):
		for x in range(grid.x):
			var cell := Vector2i(x, z)
			if height_at(cell) <= 0:
				continue
			for direction: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i(1, 1), Vector2i(-1, 1)]:
				var adjacent := cell + direction
				if height_at(adjacent) <= 0:
					continue
				if direction.x != 0 and direction.y != 0:
					if height_at(cell + Vector2i(direction.x, 0)) <= 0 or height_at(cell + Vector2i(0, direction.y)) <= 0:
						continue
				if _edge_supported(cell, adjacent, sample, size.y):
					_graph.connect_points(_index(cell), _index(adjacent))
	return ""


func _inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < grid.x and cell.y < grid.y


func _index(cell: Vector2i) -> int:
	return cell.y * grid.x + cell.x


func center(cell: Vector2i) -> Vector2i:
	return Vector2i(mini(cell.x * stride + floori(stride * 0.5), dimensions.x - 1),
		mini(cell.y * stride + floori(stride * 0.5), dimensions.y - 1))


func height_at(cell: Vector2i) -> int:
	return heights[_index(cell)] if _inside(cell) else 0


func _height(sample: Callable, point: Vector2i, ceiling: int) -> int:
	var column: Dictionary = sample.call(point.x, point.y)
	var height := int(column.get("height", 0))
	var bottom := int(column.get("bottom", 0))
	return height if height > bottom and bottom >= 0 and height <= ceiling else 0


func _edge_supported(a: Vector2i, b: Vector2i, sample: Callable, ceiling: int) -> bool:
	var start := center(a)
	var finish := center(b)
	var distance := maxi(absi(finish.x - start.x), absi(finish.y - start.y))
	if absi(height_at(a) - height_at(b)) > distance + 2 * MAX_EARTHWORK:
		return false
	# Screen for broad void crossings without sampling the whole world at
	# voxel resolution. A sub-grid gap can still exist; refinement is mandatory.
	# Two samples on cardinal edges, one on diagonals. This keeps the
	# original budget of six intermediate samples per grid point.
	var divisions := 2 if a.x != b.x and a.y != b.y else 3
	for i in range(1, divisions):
		var point := Vector2i(Vector2(start).lerp(Vector2(finish), float(i) / divisions).round())
		if _height(sample, point, ceiling) <= 0:
			return false
	return true


func corridor(start: Vector2i, finish: Vector2i) -> Dictionary:
	var bounds := Rect2i(Vector2i.ZERO, dimensions)
	if stride <= 0 or not bounds.has_point(start) or not bounds.has_point(finish):
		return {"error": "road_endpoint_outside_world"}
	var a := Vector2i(floori(float(start.x) / stride), floori(float(start.y) / stride))
	var b := Vector2i(floori(float(finish.x) / stride), floori(float(finish.y) / stride))
	if height_at(a) <= 0 or height_at(b) <= 0:
		return {"error": "road_endpoint_outside_sampled_land"}
	var path := _graph.get_point_path(_index(a), _index(b))
	if path.is_empty():
		return {"error": "road_corridor_not_found"}
	var cells: Array[Vector2i] = []
	for point: Vector2 in path:
		cells.append(Vector2i(point))
	return {"centers": cells, "stride": stride}
