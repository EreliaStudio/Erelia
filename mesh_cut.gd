extends RefCounted

const Poly=preload("res://poly.gd")

static func surface(data:Dictionary)->ArrayMesh:
	var vertices:=PackedVector3Array()
	var indices:=PackedInt32Array()
	for i in data.vertices.size(): vertices.append(Poly.vertex(data,i)-Vector3.ONE*0.5)
	for f in data.faces:
		for j in range(1,f.size()-1): indices.append_array([f[0],f[j+1],f[j]])
	var arrays:=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=vertices
	arrays[Mesh.ARRAY_INDEX]=indices
	var mesh:=ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	return mesh

static func closed(data:Dictionary)->bool:
	var edges:={}
	for f in data.faces:
		for i in f.size():
			var edge:=Vector2i(f[i],f[i-1])
			if edges.has(edge): return false
			edges[edge]=true
	for edge:Vector2i in edges:
		if not edges.has(Vector2i(edge.y,edge.x)): return false
	return not edges.is_empty()

static func unpack(mesh:ArrayMesh)->Dictionary:
	if not mesh: return {}
	var points:=mesh.get_faces()
	var result:=Poly.empty()
	var ids:={}
	for i in range(0,points.size(),3):
		var face:=[]
		for j in [0,2,1]:
			var p:=points[i+j]+Vector3.ONE*0.5
			var key:=Vector3i((p*1000000).round())
			if not ids.has(key): ids[key]=Poly.add(result,p)
			face.append(ids[key])
		if face[0]!=face[1] and face[1]!=face[2] and face[2]!=face[0]: result.faces.append(face)
	if not Poly.valid(result) or not closed(result): return {}
	return result

static func subtract(parent:Node,base:Dictionary,tool:Dictionary)->Dictionary:
	if not closed(base) or not closed(tool): return {}
	var solid:=CSGMesh3D.new()
	solid.visible=false
	solid.mesh=surface(base)
	var cutter:=CSGMesh3D.new()
	cutter.operation=CSGShape3D.OPERATION_SUBTRACTION
	cutter.mesh=surface(tool)
	solid.add_child(cutter)
	parent.add_child(solid)
	await parent.get_tree().process_frame
	if not is_instance_valid(solid): return {}
	var result:=unpack(solid.bake_static_mesh())
	solid.queue_free()
	return result
