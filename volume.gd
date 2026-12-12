extends RefCounted

const Library=preload("res://voxel_library.gd")
var collisions:Array=[]
static var builds := 0
static var material: StandardMaterial3D
var surface := SurfaceTool.new()

func _init() -> void:
	if not material:
		Library.initialize()
		material=StandardMaterial3D.new()
		material.albedo_texture=Library.gpu_texture
		material.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		material.alpha_scissor_threshold=0.5
		material.texture_filter=BaseMaterial3D.TEXTURE_FILTER_NEAREST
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
				surface.set_uv((UVS[vertex]*15.0+Vector2.ONE*0.5)/Vector2(Library.GPU_SIZE))
				surface.add_vertex(points[face[vertex]])

func attach(parent: Node3D, at:=Vector3.ZERO) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = surface.commit()
	builds += 1
	parent.add_child(part)
	part.position = at
	return part

func voxel(id:String,center:Vector3,size:Vector3,rotation:int,tint:String)->void:
	if not Library.voxels.has(id):
		block(center,size,"db4294")
		return
	var spec:Dictionary=Library.voxels[id]
	custom(Library.shapes[spec.shape],Library.resolved[id],center,size,rotation,tint)

func custom(geometry:Dictionary,faces:Array,center:Vector3,size:Vector3,rotation:int,tint:String)->void:
	for layer in ["visual","collision"]:
		var mesh:Dictionary=geometry[layer]
		var points:Array[Vector3]=[]
		for i in mesh.vertices.size():
			var local:Vector3=(Library.Poly.vertex(mesh,i)-Vector3.ONE*0.5)*size
			points.append(center+local.rotated(Vector3.UP,rotation*PI/2))
		for i in mesh.faces.size():
			var f:Array=mesh.faces[i]
			for j in range(1,f.size()-1):
				var a:=points[f[0]]
				var b:=points[f[j]]
				var c:=points[f[j+1]]
				if layer=="collision":
					collisions.append(PackedVector3Array([a,b,c]))
					continue
				var normal:=(b-a).cross(c-a).normalized()
				if normal.is_zero_approx(): continue
				var tile:=int(faces[i][0])
				surface.set_color(Color(tint))
				surface.set_normal(normal)
				for k in [0,j+1,j]:
					var uv:Array=faces[i][1][k]
					surface.set_uv(Library.texture_uv(tile,Vector2(uv[0],uv[1])))
					surface.add_vertex(points[f[k]])
