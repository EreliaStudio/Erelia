extends RefCounted

const Library=preload("res://voxel_library.gd")
var collisions:Array[AABB]=[]
static var builds := 0
static var material: StandardMaterial3D
var surface := SurfaceTool.new()

func _init() -> void:
	if not material:
		Library.initialize()
		material=StandardMaterial3D.new()
		material.albedo_texture=Library.texture
		material.texture_filter=BaseMaterial3D.TEXTURE_FILTER_NEAREST
		material.vertex_color_use_as_albedo = true
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(material)

const FACES := [[0,2,3,1],[4,5,7,6],[0,4,6,2],[1,3,7,5],[2,6,7,3],[0,1,5,4]]
const UVS := [Vector2.ZERO,Vector2.DOWN,Vector2.ONE,Vector2.RIGHT]

func block(center: Vector3, size: Vector3, color: String, ramp := false, mask := 63, turns := 0, tiles:Array=[], local:=AABB()) -> void:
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
				var mapping:=0 if tiles.is_empty() else int(tiles[side])
				var uv:Vector2=UVS[vertex]
				if not tiles.is_empty():
					var corner:int=face[vertex]
					var p:=local.position+local.size*Vector3(corner&1,(corner>>1)&1,corner>>2)+Vector3.ONE*0.5
					match side:
						0: uv=Vector2(1-p.x,1-p.y)
						1: uv=Vector2(p.x,1-p.y)
						2: uv=Vector2(p.z,1-p.y)
						3: uv=Vector2(1-p.z,1-p.y)
						4: uv=Vector2(p.x,p.z)
						5: uv=Vector2(p.x,1-p.z)
					for turn in range(mapping/64): uv=Vector2(1-uv.y,uv.x)
				var tile:=mapping%64
				surface.set_uv((Vector2(tile%8,tile/8)+(uv*15.0+Vector2.ONE*0.5)/16.0)/8.0)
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
	custom(Library.geometry[spec.shape],spec.faces,center,size,rotation,tint)

func custom(geometry:Dictionary,faces:Array,center:Vector3,size:Vector3,rotation:int,tint:String)->void:
	var angle:=rotation*PI/2
	for bounds:AABB in geometry.visual:
		block(center+(bounds.get_center()*size).rotated(Vector3.UP,angle),bounds.size*size,tint,false,63,rotation,faces,bounds)
	for bounds:AABB in geometry.collision:
		var extent:=(bounds.size*size).rotated(Vector3.UP,angle).abs()
		collisions.append(AABB(center+(bounds.get_center()*size).rotated(Vector3.UP,angle)-extent/2,extent))
