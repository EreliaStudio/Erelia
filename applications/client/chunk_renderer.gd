extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const JsonFile = preload("res://shared/content_json.gd")
const Definition = preload("res://shared/voxel/definition.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const Builder = preload("res://shared/voxel/mesh_builder.gd")

var root: String
var references: Array
var _meshes: Dictionary = {}
var geometry := Geometry.new()


func _mesh(code: int) -> Mesh:
	if _meshes.has(code):
		return _meshes[code]
	var reference: String = references[(code - 1) >> 3]
	var loaded := JsonFile.read(root.path_join(reference))
	if loaded.has("error"):
		return null
	var resolved := Definition.resolve(root, loaded["data"])
	if resolved.has("error"):
		return null
	var mesh := Builder.build(resolved["shape"], root, resolved["materials"], (code - 1) % 8)
	_meshes[code] = mesh
	return mesh


func build(coordinate: Vector3i, bytes: PackedByteArray) -> Node3D:
	var node := Node3D.new()
	node.position = Vector3(coordinate * Chunk.SIDE)
	var groups: Dictionary = {}
	for y in range(Chunk.SIDE):
		for z in range(Chunk.SIDE):
			for x in range(Chunk.SIDE):
				var point := Vector3i(x, y, z)
				var code := Chunk.cell(bytes, point)
				if code == 0:
					continue
				if not groups.has(code):
					groups[code] = []
				groups[code].append(Vector3(point) + Vector3(0.5, 0.5, 0.5))
	for code in groups:
		var mesh := _mesh(code)
		if mesh == null:
			node.free()
			return null
		var instances := MultiMesh.new()
		instances.transform_format = MultiMesh.TRANSFORM_3D
		instances.mesh = mesh
		instances.instance_count = groups[code].size()
		for i in range(instances.instance_count):
			instances.set_instance_transform(i, Transform3D(Basis.IDENTITY, groups[code][i]))
		var item := MultiMeshInstance3D.new()
		item.multimesh = instances
		node.add_child(item)
	var faces := geometry.faces(bytes)
	if not faces.is_empty():
		var shape := Geometry.shape(faces)
		var body := StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		var collider := CollisionShape3D.new()
		collider.shape = shape
		body.add_child(collider)
		node.add_child(body)
		var debug := MeshInstance3D.new()
		debug.name = "ColliderMesh"
		debug.layers = 2
		debug.mesh = Geometry.debug_mesh(shape.get_faces())
		node.add_child(debug)
	return node
