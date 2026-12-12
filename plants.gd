extends RefCounted

const Volume=preload("res://volume.gd")

static func draw(v:Volume,kind:String,at:Vector3,s:float)->void:
	match kind:
		"pine":
			v.block(at+Vector3.UP*1.6*s,Vector3(0.55,3.2,0.55)*s,"633b29")
			for i in 4:
				var width:=3.4-i*0.75
				v.block(at+Vector3.UP*(2+i)*s,Vector3(width,1.3,width)*s,["194c42","226145","378355","62a95a"][i])
		"cactus":
			v.block(at+Vector3.UP*1.25*s,Vector3(0.54,2.5,0.54)*s,"428452")
			for sign_x in [-1,1]:
				var elbow:=at+Vector3(0.43*sign_x,1.1+sign_x*0.29,0)*s
				v.block(elbow,Vector3(0.66,0.34,0.34)*s,"45884a")
				v.block(elbow+Vector3(0.26*sign_x,0.31,0)*s,Vector3(0.34,0.8,0.34)*s,"51964f")
		"reed":
			for i in 3:
				var h:=0.6+0.18*i
				v.block(at+Vector3(0.16*i-0.16,h/2,0)*s,Vector3(0.1,h,0.12)*s,"9fbb4a")
