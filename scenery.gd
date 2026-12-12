extends RefCounted

const Volume = preload("res://volume.gd")
const Valley = preload("res://valley.gd")
var rng:=RandomNumberGenerator.new()
var v:=Volume.new()

func grow(parent:Node3D, valley:Valley) -> void:
	rng.seed=valley.world.world_seed
	for side in [-1,1]:
		var z:float=side*1.38
		v.block(Vector3(-0.5,2.64,z),Vector3(10,0.2,0.21),"6b412f")
		v.block(Vector3(-0.5,3.8,z),Vector3(10,0.13,0.17),"89482a")
		for x in range(-5,5,2):
			v.block(Vector3(x,3.4,z),Vector3(0.21,1.12,0.21),"82472e")
			v.block(Vector3(x,4,z),Vector3(0.26,0.13,0.26),"f4b24e")
		for x in [-5,4]:
			v.block(Vector3(x,1.37,z),Vector3(0.48,2.74,0.48),"68544b")
			v.block(Vector3(x,0.35,z),Vector3(0.77,0.7,0.77),"918c81")
			valley.trees.append(Vector2(x,z))
	for i in 82:
		v.block(Vector3(rng.randf_range(-4.3,-0.75),-0.193,rng.randf_range(-14,14)),Vector3(0.31,0.01,0.06),"91dcdc")
	v.attach(parent)
	var barrel:=load_barrel()
	for location:Vector2 in Valley.BARS:
		var model:=MeshInstance3D.new()
		model.mesh=barrel
		model.position=Vector3(location.x,valley.floor_at(location,0),location.y)
		parent.add_child(model)

func load_barrel()->ArrayMesh:
	var data:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://barrel.json"))
	var model:=Volume.new()
	var pitch:=float(data.pitch)
	for y in data.layers.size():
		for i in 8:
			for j in 8:
				if Vector2(i-3.5,j-3.5).length()>data.layers[y]*0.5: continue
				if y>0 and y<data.layers.size()-1 and Vector2(i-3.5,j-3.5).length()<2: continue
				var color:String="374555" if y in data.hoops else data.oak[(i+j)%3]
				model.block(Vector3(i-3.5,y+0.5,j-3.5)*pitch,Vector3.ONE*pitch,color)
	Volume.builds+=1
	return model.surface.commit()
