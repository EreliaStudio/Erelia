extends RefCounted

const Volume = preload("res://volume.gd")
const Valley = preload("res://valley.gd")
var rng:=RandomNumberGenerator.new()
var v:=Volume.new()

func grow(parent:Node3D, valley:Valley) -> void:
	rng.seed=417
	for x in range(-23,24):
		for z in range(-23,20):
			if x>=-5 and x<=-1: continue
			if abs(z)<=2 or (x>=0 and x<=3): continue
			if x>=4 and x<=11 and z>=3 and z<=14: continue
			var p:=Vector2(x,z)
			var h:=valley.floor_at(p,0)
			if not is_finite(h): continue
			var base:=Vector3(x,h,z)
			var roll:=rng.randf()
			if roll<0.085:
				valley.trees.append(p)
				pine(base,rng.randf_range(0.65,1.35))
			elif roll<0.16:
				v.block(base+Vector3(0,0.12,0),Vector3(0.58,0.32,0.46),"828683")
				v.block(base+Vector3(0.24,0.09,0.21),Vector3(0.35,0.18,0.23),"a5a394")
			elif roll<0.64:
				for n in 3:
					var offset:=Vector3(rng.randf_range(-0.4,0.4),0,rng.randf_range(-0.4,0.4))
					var stem:=rng.randf_range(0.1,0.32)
					v.block(base+offset+Vector3.UP*stem/2,Vector3(0.055,stem,0.055),"619044")
					if roll<0.27:
						v.block(base+offset+Vector3.UP*stem,Vector3(0.13,0.11,0.13),["fff1cb","ffc13d","df6050"][n])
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

func pine(base:Vector3,s:float)->void:
	v.block(base+Vector3.UP*1.35*s,Vector3(0.48,2.7,0.48)*s,"613e2a")
	for i in 5:
		var width:=3.1-i*0.56
		var shade:String=["184f46","21654c","287952","448850","76a749"][i]
		var at:=base+Vector3.UP*(1.85+i*0.78)*s
		v.block(at,Vector3(width,1.08,width*0.68)*s,shade)
		v.block(at,Vector3(width*0.68,1.09,width)*s,shade)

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
