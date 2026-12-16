extends RefCounted

const Chunk = preload("res://shared/voxel/chunk.gd")
const Geometry = preload("res://shared/voxel/collision_geometry.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")

var root: String
var references: Array
var geometry := Geometry.new()
var visual := Geometry.new()
var _materials: Dictionary = {}
var _layers: Dictionary = {}


func configure(include_collision: bool = true) -> String:
	_materials.clear()
	_layers.clear()
	var error := geometry.configure(root, references) if include_collision else ""
	if error.is_empty():
		error = visual.configure(root, references, false)
	if error.is_empty():
		_configure_tiles()
	return error


# Equal-size opaque tiles share one draw per chunk. Keep the existing
# material path for translucency, incompatible assets and oversized sets.
# Images and rendering resources are created only on the owning thread.
func _configure_tiles() -> void:
	if visual.materials.size() > 128:
		return
	var images: Array[Image] = []
	var layers := {}
	var previous := ""
	var sheet: Image
	for key: String in visual.materials:
		var binding: Dictionary = visual.materials[key]
		if binding["opacity"] < 1.0:
			continue
		var loaded := TextureAsset.load_file(root, binding["texture"])
		if loaded.has("error"):
			continue
		var data: Dictionary = loaded["data"]
		var path := root.path_join(data["image"])
		if previous != path:
			sheet = TextureAsset.load_image(path)
			previous = path
		var rect: Array = data["rect"]
		var size := Vector2i(rect[2], rect[3])
		if sheet == null or size.x > 128 or size.y > 128 or (not images.is_empty() and size != images[0].get_size()):
			continue
		var tile := sheet.get_region(Rect2i(Vector2i(rect[0], rect[1]), size))
		if tile.detect_alpha() != Image.ALPHA_NONE:
			continue
		tile.convert(Image.FORMAT_RGBA8)
		layers[key] = images.size()
		images.append(tile)
	if images.size() < 2:
		return
	var tiles := Texture2DArray.new()
	if tiles.create_from_images(images) != OK:
		return
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = """shader_type spatial;
uniform sampler2DArray tiles : source_color, filter_nearest, repeat_enable;
void fragment() {
	ALBEDO = texture(tiles, vec3(UV, UV2.x)).rgb;
	ROUGHNESS = 1.0;
}
"""
	material.set_shader_parameter("tiles", tiles)
	_layers = layers
	_materials[""] = material


func _material(key: String) -> Material:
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
	material.texture_repeat = true
	material.roughness = 1.0
	if binding["opacity"] < 1.0 or image.detect_alpha() != Image.ALPHA_NONE:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_materials[key] = material
	return material


# Collect plain mesh arrays and collision faces on a worker; no Nodes,
# textures, GPU meshes or physics resources are created here. The renderer's
# collectors must only be used by one task at a time.
func prepare(bytes: PackedByteArray, neighbors: Dictionary = {}, include_collision: bool = true) -> Dictionary:
	var batch := visual.bake(bytes, neighbors, true, geometry if include_collision else null, _layers)
	var surfaces: Dictionary = {}
	for key in batch.groups:
		var group := batch.groups[key]
		if group.positions.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = group.positions
		arrays[Mesh.ARRAY_NORMAL] = group.normals
		arrays[Mesh.ARRAY_TEX_UV] = group.uvs
		arrays[Mesh.ARRAY_INDEX] = group.indices
		if not group.layers.is_empty():
			arrays[Mesh.ARRAY_TEX_UV2] = group.layers
		surfaces[key] = arrays
	return {"surfaces": surfaces, "faces": batch.faces}


func build(coordinate: Vector3i, bytes: PackedByteArray, neighbors: Dictionary = {}, include_collision: bool = true, debug_collision: bool = true) -> Node3D:
	return publish(coordinate, prepare(bytes, neighbors, include_collision), debug_collision)


func publish(coordinate: Vector3i, prepared: Dictionary, debug_collision: bool = true) -> Node3D:
	var node := Node3D.new()
	node.position = Vector3(coordinate * Chunk.SIDE)
	var surfaces: Dictionary = prepared["surfaces"]
	var mesh := ArrayMesh.new() if not surfaces.is_empty() else null
	var visual_triangles := 0
	for key in surfaces:
		var material := _material(key)
		if material == null:
			node.free()
			return null
		var arrays: Array = surfaces[key]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(mesh.get_surface_count() - 1, material)
		visual_triangles += int(arrays[Mesh.ARRAY_INDEX].size() / 3)
	if mesh != null and mesh.get_surface_count() > 0:
		var visible_mesh := MeshInstance3D.new()
		visible_mesh.name = "VisualMesh"
		visible_mesh.mesh = mesh
		node.add_child(visible_mesh)
	var faces: PackedVector3Array = prepared["faces"]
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
		if debug_collision:
			ensure_debug_mesh(node)
	node.set_meta("visual_triangles", visual_triangles)
	node.set_meta("collision_triangles", int(faces.size() / 3))
	return node


# Collider-only rendering is a diagnostic; do not allocate another triangle
# mesh for every streamed chunk during normal play.
static func ensure_debug_mesh(node: Node3D) -> void:
	if node.has_node("ColliderMesh"):
		return
	var body := node.get_node_or_null("Collider") as StaticBody3D
	if body == null:
		return
	var collider := body.get_child(0) as CollisionShape3D
	var debug := MeshInstance3D.new()
	debug.name = "ColliderMesh"
	debug.layers = 2
	debug.mesh = Geometry.debug_mesh(collider.shape.get_faces())
	node.add_child(debug)


static func remove_debug_mesh(node: Node3D) -> void:
	var debug := node.get_node_or_null("ColliderMesh")
	if debug != null:
		node.remove_child(debug)
		debug.queue_free()


# Count the actual mesh surfaces, not the input voxel polygons.
static func triangle_count(node: Node3D, collider: bool = false) -> int:
	var instance := node.get_node_or_null("ColliderMesh" if collider else "VisualMesh") as MeshInstance3D
	if instance == null:
		if collider:
			var body := node.get_node_or_null("Collider") as StaticBody3D
			if body != null:
				var shape := (body.get_child(0) as CollisionShape3D).shape as ConcavePolygonShape3D
				return int(shape.get_faces().size() / 3)
		return 0
	return int(instance.mesh.get_faces().size() / 3)
