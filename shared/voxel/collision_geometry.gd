extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const CubeMesher = preload("res://shared/voxel/cube_mesher.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")
const DIRECTIONS := [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.DOWN, Vector3i.UP, Vector3i.FORWARD, Vector3i.BACK]
const EPSILON := 0.00001

var _cubes := PackedByteArray()
var _templates: Dictionary = {}
var _inner: Dictionary = {}
var _outer: Dictionary = {}
var _cache: Dictionary = {}
var materials: Dictionary = {}


func configure(root: String, references: Array, collision: bool = true) -> String:
	_templates.clear()
	_cubes.resize(1 + references.size() * 8)
	_cubes.fill(0)
	_inner.clear()
	_outer.clear()
	_cache.clear()
	materials.clear()
	for i in range(references.size()):
		var loaded := JsonFile.read(root.path_join(references[i]))
		if loaded.has("error"):
			return str(loaded["error"])
		var geometry := Definition.resolve_geometry(root, loaded["data"])
		if geometry.has("error"):
			return str(geometry["error"])
		var shape_data: Dictionary = geometry["collision_shape"] if collision else geometry["shape"]
		for orientation in range(8):
			var code := i * 8 + 1 + orientation
			var inner: Array = []
			var outer: Dictionary = {}
			for polygon in shape_data["polygons"]:
				var vertices: Array = []
				for vertex in polygon["vertices"]:
					vertices.append({"position": Builder.orient(Shape.vector3(vertex["position"]), orientation),
						"uv": Shape.vector2(vertex["uv"])})
				if orientation >= 4:
					vertices.reverse()
				var normal: Vector3 = (vertices[1]["position"] - vertices[0]["position"]).cross(vertices[2]["position"] - vertices[0]["position"]).normalized()
				var side := boundary(vertices)
				var binding: Dictionary = {"texture": "", "opacity": 1.0} if collision else geometry["bindings"][polygon["slot"]]
				var key := str(binding["texture"]) + "|" + str(float(binding["opacity"]))
				materials[key] = binding
				var entry := {"vertices": vertices, "normal": normal, "material": key}
				if side == Vector3i.ZERO:
					inner.append(_triangulate(entry))
				else:
					if not outer.has(side):
						outer[side] = []
					outer[side].append(entry)
			_inner[code] = inner
			_outer[code] = outer
			_register_cube(code, geometry, inner, outer)
	return ""


# Immutable configured polygon tables can be shared across worker-owned
# collectors. Each collector owns its mutable, bounded clipping cache.
func fork() -> RefCounted:
	var result = get_script().new()
	result._cubes = _cubes
	result._templates = _templates
	result._inner = _inner
	result._outer = _outer
	result.materials = materials
	return result


# Sparkle Shell::Outer is a polygon on a unit-cell boundary.
# Shell::Inner is everything else; it is not clipped by adjacent cells.
static func boundary(vertices: Array) -> Vector3i:
	for axis in range(3):
		for plane in [0.0, 1.0]:
			var matches := true
			for vertex in vertices:
				if absf(vertex["position"][axis] - plane) > EPSILON:
					matches = false
					break
			if matches:
				var side := Vector3i.ZERO
				side[axis] = -1 if plane == 0.0 else 1
				return side
	return Vector3i.ZERO


static func _project(point: Vector3, side: Vector3i) -> Vector2:
	if side.x != 0:
		return Vector2(point.y, point.z)
	if side.y != 0:
		return Vector2(point.x, point.z)
	return Vector2(point.x, point.y)


static func _area(vertices: Array, side: Vector3i) -> float:
	var area := 0.0
	for i in range(vertices.size()):
		area += _project(vertices[i]["position"], side).cross(_project(vertices[(i + 1) % vertices.size()]["position"], side))
	return area * 0.5


static func _split(vertices: Array, a: Vector2, b: Vector2, side: Vector3i, winding: float) -> Dictionary:
	var inside: Array = []
	var outside: Array = []
	for i in range(vertices.size()):
		var p: Dictionary = vertices[i]
		var q: Dictionary = vertices[(i + 1) % vertices.size()]
		var dp := winding * (b - a).cross(_project(p["position"], side) - a)
		var dq := winding * (b - a).cross(_project(q["position"], side) - a)
		if absf(dp) <= EPSILON:
			dp = 0.0
		if absf(dq) <= EPSILON:
			dq = 0.0
		if dp >= 0.0:
			inside.append(p)
		else:
			outside.append(p)
		if (dp >= 0.0) != (dq >= 0.0) and absf(dp - dq) > 0.000000000001:
			var t := clampf(dp / (dp - dq), 0.0, 1.0)
			var position: Vector3 = p["position"].lerp(q["position"], t)
			var uv: Vector2 = p["uv"].lerp(q["uv"], t)
			var vertex := {"position": position, "uv": uv}
			inside.append(vertex)
			outside.append(vertex)
	return {"inside": inside, "outside": outside}


# Convex difference: retain outside fragments at every edge of the blocker.
# Interpolate UVs at clipping intersections (same algorithm as Sparkle).
static func subtract(source: Array, blocker: Array, side: Vector3i) -> Array:
	var visible: Array = []
	var remaining := source
	var winding := 1.0 if _area(blocker, side) >= 0.0 else -1.0
	for i in range(blocker.size()):
		if remaining.size() < 3:
			break
		var pieces := _split(remaining, _project(blocker[i]["position"], side),
			_project(blocker[(i + 1) % blocker.size()]["position"], side), side, winding)
		var outside: Array = pieces["outside"]
		if outside.size() >= 3 and absf(_area(outside, side)) > EPSILON * EPSILON:
			visible.append(outside)
		remaining = pieces["inside"]
	return visible


static func _triangulate(polygon: Dictionary) -> Dictionary:
	var points := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var vertices: Array = polygon["vertices"]
	for i in range(1, vertices.size() - 1):
		var a: Vector3 = vertices[0]["position"]
		var b: Vector3 = vertices[i]["position"]
		var c: Vector3 = vertices[i + 1]["position"]
		if (b - a).cross(c - a).length_squared() <= EPSILON * EPSILON:
			continue
		indices.append(0)
		indices.append(i + 1)
		indices.append(i)
	if not indices.is_empty():
		for vertex in vertices:
			points.append(vertex["position"])
			var uv: Vector2 = vertex["uv"]
			uvs.append(Vector2(uv.x, 1.0 - uv.y))
	return {"points": points, "indices": indices, "uvs": uvs, "normal": polygon["normal"], "material": polygon["material"]}


func _visible(code: int, blocker: int, side: Vector3i) -> Array:
	var key := Vector3i(code, blocker, DIRECTIONS.find(side))
	if _cache.has(key):
		return _cache[key]
	var result: Array = []
	var blockers: Array = _outer.get(blocker, {}).get(-side, [])
	for polygon in _outer[code].get(side, []):
		var pieces: Array = [polygon["vertices"]]
		for occluder in blockers:
			var binding: Dictionary = materials[occluder["material"]]
			if binding["opacity"] < 1.0 and occluder["material"] != polygon["material"]:
				continue
			if occluder["normal"].dot(Vector3(side)) >= 0.0:
				continue
			var next: Array = []
			for piece in pieces:
				next.append_array(subtract(piece, occluder["vertices"], side))
			pieces = next
			if pieces.is_empty():
				break
		for piece in pieces:
			result.append(_triangulate({"vertices": piece, "normal": polygon["normal"], "material": polygon["material"]}))
	# Bound the cache for unusually large authored catalogs.
	if _cache.size() >= 65536:
		_cache.clear()
	_cache[key] = result
	return result


static func neighbor_code(bytes: PackedByteArray, neighbors: Dictionary, point: Vector3i, side: Vector3i) -> int:
	var other := point + side
	if other.x >= 0 and other.y >= 0 and other.z >= 0 and other.x < Chunk.SIDE and other.y < Chunk.SIDE and other.z < Chunk.SIDE:
		return Chunk.cell(bytes, other)
	if not neighbors.has(side):
		return 0
	return Chunk.cell(neighbors[side], other - side * Chunk.SIDE)


class Surface:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var layers := PackedVector2Array()
	var indices := PackedInt32Array()


class Bake:
	var groups: Dictionary[String, Surface] = {}
	var faces := PackedVector3Array()
	var layers: Dictionary = {}

	func surface(key: String) -> Surface:
		var group := "" if layers.has(key) else key
		if not groups.has(group):
			groups[group] = Surface.new()
		return groups[group]


# Only use the fast path when the same geometry is valid for both
# controllers. Never infer occlusion or collision from asset filenames.
func _register_cube(code: int, geometry: Dictionary, inner: Array, outer: Dictionary) -> void:
	if not inner.is_empty() or outer.size() != 6 or not is_same(geometry["shape"], geometry["collision_shape"]):
		return
	for binding: Dictionary in geometry["bindings"].values():
		if binding["opacity"] != 1.0:
			return
	var quads: Array[Dictionary] = []
	for side: Vector3i in DIRECTIONS:
		if outer[side].size() != 1:
			return
		var polygon: Dictionary = outer[side][0]
		var axes := CubeMesher.uv_axes(polygon, side)
		if axes.x < 0 or axes.y < 0:
			return
		var part := _triangulate(polygon)
		part["axes"] = axes
		quads.append(part)
	_cubes[code] = 1
	_templates[code] = quads


func _quad(batch: Bake, code: int, face: int, point: Vector3, size: Vector3, visual: bool, collision: bool) -> void:
	var part: Dictionary = _templates[code][face]
	var points: PackedVector3Array = part["points"]
	var indices: PackedInt32Array = part["indices"]
	if collision:
		for index in indices:
			batch.faces.append(point + points[index] * size)
	if not visual:
		return
	var key: String = part["material"]
	var surface := batch.surface(key)
	var axes: Vector2i = part["axes"]
	var repeat := Vector2(size[axes.x], size[axes.y])
	var uvs: PackedVector2Array = part["uvs"]
	var offset := surface.positions.size()
	var layer := int(batch.layers.get(key, -1))
	for j in range(4):
		surface.positions.append(point + points[j] * size)
		surface.normals.append(part["normal"])
		surface.uvs.append(uvs[j] * repeat)
		if layer >= 0:
			surface.layers.append(Vector2(layer, 0))
	for j in indices:
		surface.indices.append(offset + j)


func _append(batch: Bake, parts: Array, point: Vector3, visual: bool) -> void:
	for part in parts:
		var points: PackedVector3Array = part["points"]
		var indices: PackedInt32Array = part["indices"]
		if not visual:
			for index in indices:
				batch.faces.append(point + points[index])
			continue
		var key: String = part["material"]
		var surface := batch.surface(key)
		var layer := int(batch.layers.get(key, -1))
		var offset := surface.positions.size()
		for index in indices:
			surface.indices.append(offset + index)
		for vertex in points:
			surface.positions.append(point + vertex)
			surface.normals.append(part["normal"])
			if layer >= 0:
				surface.layers.append(Vector2(layer, 0))
		surface.uvs.append_array(part["uvs"])


func _details(batch: Bake, scan: CubeMesher, bytes: PackedByteArray, neighbors: Dictionary, visual: bool) -> void:
	for point in scan.details:
		var code := Chunk.cell(bytes, point)
		_append(batch, _inner[code], Vector3(point), visual)
		for side in _outer[code]:
			var parts := _visible(code, neighbor_code(bytes, neighbors, point, side), side)
			_append(batch, parts, Vector3(point), visual)
	for edge in scan.clipped:
		var point := Vector3i(edge.x, edge.y, edge.z)
		var side: Vector3i = DIRECTIONS[edge.w]
		var parts := _visible(Chunk.cell(bytes, point), neighbor_code(bytes, neighbors, point, side), side)
		_append(batch, parts, Vector3(point), visual)


# Scan once for both visual and physical meshes. Only partial faces and
# non-cubes need separate clipping against authored collision shapes.
func bake(bytes: PackedByteArray, neighbors: Dictionary, visual: bool, collider: RefCounted, layers: Dictionary = {}) -> Bake:
	var batch := Bake.new()
	if Chunk.is_empty(bytes):
		return batch
	batch.layers = layers
	var scan := CubeMesher.new()
	var emit := func(code: int, face: int, origin: Vector3, size: Vector3) -> void:
		_quad(batch, code, face, origin, size, visual, collider != null)
	scan.scan(bytes, neighbors, _cubes, DIRECTIONS, emit)
	if visual:
		_details(batch, scan, bytes, neighbors, true)
	if collider != null:
		collider._details(batch, scan, bytes, neighbors, false)
	return batch


func faces(bytes: PackedByteArray, neighbors: Dictionary = {}) -> PackedVector3Array:
	return bake(bytes, neighbors, false, self).faces


static func shape(triangles: PackedVector3Array) -> ConcavePolygonShape3D:
	var result := ConcavePolygonShape3D.new()
	result.set_faces(triangles)
	return result


static func debug_mesh(triangles: PackedVector3Array) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(0, triangles.size(), 3):
		var normal := (triangles[i + 2] - triangles[i]).cross(triangles[i + 1] - triangles[i]).normalized()
		for j in range(3):
			surface.set_normal(normal)
			surface.set_uv(Vector2.ZERO if j == 0 else (Vector2.RIGHT if j == 1 else Vector2.DOWN))
			surface.add_vertex(triangles[i + j])
	var material := ShaderMaterial.new()
	var shader := Shader.new()
	shader.code = """shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
void fragment() {
	vec3 barycentric = vec3(UV.x, UV.y, 1.0 - UV.x - UV.y);
	vec3 width = max(fwidth(barycentric), vec3(0.00001));
	vec3 edge = smoothstep(vec3(0.0), width * 0.85, barycentric);
	float interior = min(edge.x, min(edge.y, edge.z));
	ALBEDO = mix(vec3(0.12, 0.26, 0.25), vec3(0.35, 0.78, 0.71), interior);
	ROUGHNESS = 1.0;
}
"""
	material.shader = shader
	surface.set_material(material)
	return surface.commit()
