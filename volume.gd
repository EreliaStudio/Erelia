extends RefCounted

static var builds := 0
static var material: StandardMaterial3D
var surface := SurfaceTool.new()

func _init() -> void:
	if not material:
		var tile := Image.create(16, 16, true, Image.FORMAT_RGB8)
		for y in 16:
			for x in 16:
				var light := 0.88 + 0.12 * (hash(Vector2i(x,y)) % 17) / 16.0
				tile.set_pixel(x,y,Color(light, light, light))
		tile.generate_mipmaps()
		material = StandardMaterial3D.new()
		material.albedo_texture = ImageTexture.create_from_image(tile)
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
		material.vertex_color_use_as_albedo = true
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(material)

const FACES := [[0,2,3,1],[4,5,7,6],[0,4,6,2],[1,3,7,5],[2,6,7,3],[0,1,5,4]]
const UVS := [Vector2.ZERO,Vector2.DOWN,Vector2.ONE,Vector2.RIGHT]

func block(center: Vector3, size: Vector3, color: String, ramp := false, mask := 63, turns := 0) -> void:
	var points: Array[Vector3] = []
	for i in 8:
		var y := (i >> 1) & 1
		if ramp and i >= 4:
			y = 0
		var offset:=size * Vector3((i & 1)-0.5,y-0.5,(i>>2)-0.5)
		points.append(center + (offset.rotated(Vector3.UP,turns*PI/2) if turns else offset))
	surface.set_color(Color(color))
	for side in 6:
		if not mask & (1 << side):
			continue
		var face: Array = FACES[side]
		for tri: Array in [[0,1,2],[0,2,3]]:
			var a := points[face[tri[0]]]
			var b := points[face[tri[1]]]
			var c := points[face[tri[2]]]
			var normal := (b-a).cross(c-a)
			if normal.is_zero_approx():
				continue
			surface.set_normal(normal.normalized())
			for vertex: int in [tri[0],tri[2],tri[1]]:
				surface.set_uv(UVS[vertex])
				surface.add_vertex(points[face[vertex]])

func attach(parent: Node3D, at:=Vector3.ZERO) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = surface.commit()
	builds += 1
	parent.add_child(part)
	part.position = at
	return part
