extends VBoxContainer

const Terrain = preload("res://shared/voxel/world_terrain.gd")
const Preview = preload("res://applications/content_studio/voxel_preview.gd")
const COLORS := [Color("#80ae67"), Color("#b1c47b"), Color("#73899c"), Color("#6a9366"), Color("#c2a678")]

var _preview := Preview.new()
var _description := Label.new()


func _ready() -> void:
	_description.text = "World overview"
	add_child(_description)
	add_child(_preview)
	var hint := Label.new()
	hint.text = "Middle drag: orbit | Wheel: zoom | Gold: spawn | Three-voxel terraces | Sampled envelope, not detailed passage shapes or prefabs"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(hint)


func generate(terrain: Terrain) -> void:
	var stride := maxi(1, ceili(float(maxi(terrain.dimensions.x, terrain.dimensions.z)) / 96.0))
	var sampler := terrain.column_sampler()
	var grid := Vector2i(ceili(float(terrain.dimensions.x) / stride), ceili(float(terrain.dimensions.z) / stride))
	var samples: Dictionary = {}
	var spawn := terrain.spawn()
	for z in range(grid.y):
		for x in range(grid.x):
			var gx := mini(terrain.dimensions.x - 1, x * stride + int(stride / 2))
			var gz := mini(terrain.dimensions.z - 1, z * stride + int(stride / 2))
			var sample: Dictionary = sampler.call(gx, gz)
			if sample["height"] > 0:
				samples[Vector2i(x, z)] = sample
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var scale := 1.8 / float(maxi(terrain.dimensions.x, terrain.dimensions.z))
	var center := Vector3(terrain.dimensions.x * 0.5, spawn.y * 0.65, terrain.dimensions.z * 0.5)
	var spawn_tile := Vector2i(floori(spawn.x / stride), floori(spawn.z / stride))
	for point in samples:
		var sample: Dictionary = samples[point]
		var x := float(point.x * stride)
		var z := float(point.y * stride)
		var right := minf(x + stride, terrain.dimensions.x)
		var back := minf(z + stride, terrain.dimensions.z)
		var h := float(sample["height"])
		var b := float(sample["bottom"])
		var corners := [Vector3(x, h, z), Vector3(right, h, z), Vector3(right, h, back), Vector3(x, h, back)]
		var color: Color = COLORS[absi(str(sample["dominant"]).hash()) % COLORS.size()]
		if point == spawn_tile:
			color = Color("#ffd15c")
		_quad(surface, corners, Vector3.UP, color, center, scale)
		var bottom := [Vector3(x, b, z), Vector3(right, b, z), Vector3(right, b, back), Vector3(x, b, back)]
		_quad(surface, bottom, Vector3.DOWN, Color("#625b64"), center, scale)
		var sides := [Vector2i(0, -1), Vector2i.RIGHT, Vector2i(0, 1), Vector2i.LEFT]
		for i in range(4):
			var next: Dictionary = samples.get(point + sides[i], {})
			var normal := Vector3(sides[i].x, 0, sides[i].y)
			var a: Vector3 = corners[i]
			var c: Vector3 = corners[(i + 1) % 4]
			if next.is_empty():
				_wall(surface, a, c, b, h, normal, center, scale)
			else:
				_wall(surface, a, c, maxf(b, float(next["height"])), h, normal, center, scale)
				_wall(surface, a, c, b, minf(h, float(next["bottom"])), normal, center, scale)
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 1.0
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	surface.set_material(material)
	_preview.show_mesh(surface.commit() if not samples.is_empty() else null)
	_description.text = "%d × %d × %d voxels | %d sampled land columns | sample stride %d" % [terrain.dimensions.x, terrain.dimensions.y, terrain.dimensions.z, samples.size(), stride]


func _wall(surface: SurfaceTool, a: Vector3, c: Vector3, low: float, high: float, normal: Vector3, center: Vector3, scale: float) -> void:
	if high <= low:
		return
	_quad(surface, [Vector3(a.x, high, a.z), Vector3(c.x, high, c.z), Vector3(c.x, low, c.z), Vector3(a.x, low, a.z)],
		normal, Color("#897865"), center, scale)


func _quad(surface: SurfaceTool, points: Array, normal: Vector3, color: Color, center: Vector3, scale: float) -> void:
	var cross: Vector3 = (points[1] - points[0]).cross(points[2] - points[0])
	var indices := [0, 2, 1, 0, 3, 2] if cross.dot(normal) > 0 else [0, 1, 2, 0, 2, 3]
	for index in indices:
		surface.set_normal(normal)
		surface.set_color(color)
		surface.add_vertex((points[index] - center) * scale)
