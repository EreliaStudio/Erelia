extends RefCounted

var surface := SurfaceTool.new()
static var material: StandardMaterial3D

func _init() -> void:
 if not material:
  material = StandardMaterial3D.new()
  material.vertex_color_use_as_albedo = true
  material.cull_mode = BaseMaterial3D.CULL_DISABLED
 surface.begin(Mesh.PRIMITIVE_TRIANGLES)
 surface.set_material(material)

func block(center: Vector3, size: Vector3, color: String, ramp := false) -> void:
 var points: Array[Vector3] = []
 for i in 8:
  var y := (i>>1)&1
  if ramp and i<4: y=0
  points.append(center+size*Vector3((i&1)-0.5,y-0.5,(i>>2)-0.5))
 surface.set_color(Color(color))
 for face: Array in [[0,2,3,1],[4,5,7,6],[0,4,6,2],[1,3,7,5],[2,6,7,3],[0,1,5,4]]:
  for t: Array in [[0,1,2],[0,2,3]]:
   var a:=points[face[t[0]]]
   var b:=points[face[t[1]]]
   var c:=points[face[t[2]]]
   var normal:=(b-a).cross(c-a)
   if normal.is_zero_approx(): continue
   surface.set_normal(normal.normalized())
   surface.add_vertex(a)
   surface.add_vertex(c)
   surface.add_vertex(b)

func attach(parent: Node3D, at:=Vector3.ZERO) -> MeshInstance3D:
 var part:=MeshInstance3D.new()
 part.mesh=surface.commit()
 parent.add_child(part)
 part.position=at
 return part
