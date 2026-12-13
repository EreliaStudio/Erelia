extends RefCounted

const Shape = preload("res://shared/voxel/shape.gd")
const TextureAsset = preload("res://shared/voxel/texture.gd")
const COLORS := [Color("#85b86a"), Color("#b09062"), Color("#7899bf"), Color("#ce967b"), Color("#ab8cc8")]


static func orient(position: Vector3, orientation: int) -> Vector3:
	var p := position - Vector3(0.5, 0.5, 0.5)
	if orientation >= 4:
		p.y = -p.y
	for i in range(orientation % 4):
		p = Vector3(p.z, p.y, -p.x)
	return p + Vector3(0.5, 0.5, 0.5)


static func build(shape: Dictionary, root: String = "", bindings: Dictionary = {}, orientation: int = 0, selected: int = -1) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var groups: Dictionary = {}
	for i in range(shape["polygons"].size()):
		var polygon: Dictionary = shape["polygons"][i]
		var key: String = polygon["slot"]
		if i == selected:
			key = "@selected"
		if not groups.has(key):
			groups[key] = SurfaceTool.new()
			groups[key].begin(Mesh.PRIMITIVE_TRIANGLES)
		var surface: SurfaceTool = groups[key]
		var vertices: Array = polygon["vertices"]
		# Sparkle fixtures use outward CCW normals. Godot front faces are CW.
		var a := orient(Shape.vector3(vertices[0]["position"]), orientation)
		var b := orient(Shape.vector3(vertices[1]["position"]), orientation)
		var c := orient(Shape.vector3(vertices[2]["position"]), orientation)
		var normal := (b - a).cross(c - a).normalized()
		if orientation >= 4:
			normal = -normal
		for j in range(1, vertices.size() - 1):
			var indices := [0, j, j + 1] if orientation >= 4 else [0, j + 1, j]
			for index in indices:
				var vertex: Dictionary = vertices[index]
				var uv := Shape.vector2(vertex["uv"])
				surface.set_uv(Vector2(uv.x, 1.0 - uv.y))
				surface.set_normal(normal)
				surface.add_vertex(orient(Shape.vector3(vertex["position"]), orientation) - Vector3(0.5, 0.5, 0.5))
	for key in groups:
		var material := StandardMaterial3D.new()
		material.roughness = 1.0
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		if key == "@selected":
			material.albedo_color = Color("#ffc44d")
		elif bindings.has(key):
			var binding: Dictionary = bindings[key]
			var image := TextureAsset.crop(root, binding["texture"])
			if image != null:
				material.albedo_texture = ImageTexture.create_from_image(image)
			material.albedo_color.a = float(binding["opacity"])
			if binding["opacity"] < 1 or (image != null and image.detect_alpha() != Image.ALPHA_NONE):
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		else:
			material.albedo_color = COLORS[shape["slots"].keys().find(key) % COLORS.size()]
		var surface: SurfaceTool = groups[key]
		surface.set_material(material)
		surface.commit(mesh)
	return mesh
