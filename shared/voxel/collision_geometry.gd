extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Shape = preload("res://shared/voxel/shape.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")
const DIRECTIONS := [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.DOWN, Vector3i.UP, Vector3i.FORWARD, Vector3i.BACK]

var _polygons: Dictionary = {}
var _full: Dictionary = {}


func configure(root: String, references: Array) -> String:
	for i in range(references.size()):
		var loaded := JsonFile.read(root.path_join(references[i]))
		if loaded.has("error"):
			return str(loaded["error"])
		var geometry := Definition.resolve_geometry(root, loaded["data"])
		if geometry.has("error"):
			return str(geometry["error"])
		for orientation in range(8):
			var code := i * 8 + 1 + orientation
			var polygons: Array[Dictionary] = []
			var complete_faces: Dictionary = {}
			for polygon in geometry["shape"]["polygons"]:
				var points := PackedVector3Array()
				for vertex in polygon["vertices"]:
					points.append(Builder.orient(Shape.vector3(vertex["position"]), orientation))
				var side := _side(points)
				var triangles := PackedVector3Array()
				for j in range(1, points.size() - 1):
					triangles.append(points[0])
					triangles.append(points[j] if orientation >= 4 else points[j + 1])
					triangles.append(points[j + 1] if orientation >= 4 else points[j])
				polygons.append({"side": side, "faces": triangles})
				if side != Vector3i.ZERO and _full_face(points):
					complete_faces[side] = true
			_polygons[code] = polygons
			_full[code] = complete_faces.size() == 6 and polygons.size() == 6
	return ""


static func _side(points: PackedVector3Array) -> Vector3i:
	for axis in range(3):
		for boundary in [0.0, 1.0]:
			var matches := true
			for point in points:
				if not is_equal_approx(point[axis], boundary):
					matches = false
					break
			if matches:
				var side := Vector3i.ZERO
				side[axis] = -1 if boundary == 0.0 else 1
				return side
	return Vector3i.ZERO


static func _full_face(points: PackedVector3Array) -> bool:
	if points.size() != 4:
		return false
	for point in points:
		for axis in range(3):
			if not is_equal_approx(point[axis], 0.0) and not is_equal_approx(point[axis], 1.0):
				return false
	return true


# Immutable lookup tables allow worker-side generation. Cull only faces
# entirely covered by a full neighbor in this chunk; retain boundary faces.
func faces(bytes: PackedByteArray) -> PackedVector3Array:
	var result := PackedVector3Array()
	for y in range(Chunk.SIDE):
		for z in range(Chunk.SIDE):
			for x in range(Chunk.SIDE):
				var point := Vector3i(x, y, z)
				var code := Chunk.cell(bytes, point)
				if code == 0:
					continue
				for polygon in _polygons[code]:
					var side: Vector3i = polygon["side"]
					var neighbor := point + side
					if side != Vector3i.ZERO and neighbor.x >= 0 and neighbor.y >= 0 and neighbor.z >= 0 and neighbor.x < Chunk.SIDE and neighbor.y < Chunk.SIDE and neighbor.z < Chunk.SIDE:
						if _full.get(Chunk.cell(bytes, neighbor), false):
							continue
					for vertex in polygon["faces"]:
						result.append(Vector3(point) + vertex)
	return result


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
			surface.add_vertex(triangles[i + j])
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#58c7b5")
	material.roughness = 1.0
	surface.set_material(material)
	return surface.commit()
