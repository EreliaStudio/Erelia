extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")

var root: String
var references: Array
var geometry := Geometry.new()
var visual := Geometry.new()
var _materials: Dictionary = {}


func configure(include_collision: bool = true) -> String:
	var error := geometry.configure(root, references) if include_collision else ""
	return visual.configure(root, references, false) if error.is_empty() else error


func _material(key: String) -> StandardMaterial3D:
	if _materials.has(key):
		return _materials[key]
	var binding: Dictionary = visual.materials[key]
	var loaded := TextureAsset.load_file(root, binding["texture"])
	if loaded.has("error"):
		return null
	var image := TextureAsset.crop(root, loaded["data"])
	if image == null:
		return null
	var material := StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.albedo_color.a = float(binding["opacity"])
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.roughness = 1.0
	if binding["opacity"] < 1.0 or image.detect_alpha() != Image.ALPHA_NONE:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_materials[key] = material
	return material


func build(coordinate: Vector3i, bytes: PackedByteArray, neighbors: Dictionary = {}, include_collision: bool = true) -> Node3D:
	var node := Node3D.new()
	node.position = Vector3(coordinate * Chunk.SIDE)
	var mesh := ArrayMesh.new()
	var groups := visual.collect(bytes, neighbors, true)
	for key in groups:
		var group: Dictionary = groups[key]
		if group["positions"].is_empty():
			continue
		var material := _material(key)
		if material == null:
			node.free()
			return null
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(group["positions"])
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(group["normals"])
		arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array(group["uvs"])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)
	if mesh.get_surface_count() > 0:
		var visible_mesh := MeshInstance3D.new()
		visible_mesh.name = "VisualMesh"
		visible_mesh.mesh = mesh
		node.add_child(visible_mesh)
	var faces := geometry.faces(bytes, neighbors) if include_collision else PackedVector3Array()
	if not faces.is_empty():
		var shape := Geometry.shape(faces)
		var body := StaticBody3D.new()
		body.name = "Collider"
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
	node.set_meta("visual_triangles", triangle_count(node))
	node.set_meta("collision_triangles", triangle_count(node, true))
	return node


# Count the actual mesh surfaces, not the input voxel polygons.
static func triangle_count(node: Node3D, collider: bool = false) -> int:
	var instance := node.get_node_or_null("ColliderMesh" if collider else "VisualMesh") as MeshInstance3D
	if instance == null:
		return 0
	return int(instance.mesh.get_faces().size() / 3)
