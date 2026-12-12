extends Node3D

const Volume = preload("res://volume.gd")
var limbs:Array[Node3D]=[]
var equipment:Node3D
var phase:=0.0
var swing:=0.0

func create(coat:String)->void:
	var v:=Volume.new()
	v.block(Vector3(0,0.94,0),Vector3(0.48,0.63,0.32),coat)
	v.block(Vector3(0,0.8,0),Vector3(0.51,0.10,0.35),"5a392b")
	v.block(Vector3(0,0.8,-0.184),Vector3(0.12,0.09,0.03),"efb23f")
	v.block(Vector3(0,1.25,0),Vector3(0.55,0.13,0.41),"e29726")
	v.block(Vector3(0.11,1.12,-0.19),Vector3(0.12,0.27,0.05),"f4b538")
	v.block(Vector3(0,1.49,0),Vector3(0.48,0.45,0.45),"e1a26d")
	v.block(Vector3(0,1.704,0),Vector3(0.55,0.192,0.54),"553024")
	v.block(Vector3(0,1.51,0.18),Vector3(0.54,0.27,0.17),"402433")
	for i in 6:
		v.block(Vector3(-0.21+i*0.084,1.64+0.04*sin(i*2.0),-0.23),Vector3(0.09,0.16,0.09),"713d26")
	for sign_x in [-1,1]:
		v.block(Vector3(0.112*sign_x,1.48,-0.23),Vector3(0.058,0.098,0.023),"312031")
		v.block(Vector3(0.24*sign_x,1.57,0),Vector3(0.05,0.19,0.38),"553024")
		v.block(Vector3(0.18*sign_x,1.03,0.17),Vector3(0.06,0.38,0.04),"543629")
	v.block(Vector3(0,1.0,0.245),Vector3(0.4,0.41,0.19),"85472c")
	v.block(Vector3(0,1.09,0.34),Vector3(0.42,0.18,0.05),"ad6135")
	v.block(Vector3(0,1.03,0.37),Vector3(0.07,0.09,0.02),"f8ba46")
	v.attach(self)
	for side in [-1,1]:
		var leg:=Volume.new()
		leg.block(Vector3(0,-0.22,0),Vector3(0.2,0.44,0.23),"293249")
		leg.block(Vector3(0,-0.51,-0.025),Vector3(0.22,0.28,0.31),"573329")
		leg.block(Vector3(0,-0.4,0),Vector3(0.23,0.07,0.28),"915334")
		limbs.append(leg.attach(self,Vector3(side*0.127,0.65,0)))
		var arm:=Volume.new()
		arm.block(Vector3(0,-0.18,0),Vector3(0.18,0.46,0.25),coat)
		arm.block(Vector3(0,-0.39,0),Vector3(0.19,0.065,0.26),"f2b438")
		arm.block(Vector3(0,-0.49,0),Vector3(0.16,0.15,0.2),"d48e5a")
		limbs.append(arm.attach(self,Vector3(side*0.342,1.17,0)))
	var prop:=Volume.new()
	prop.block(Vector3(0,0,-0.45),Vector3(0.065,0.115,0.68),"c1d9e3")
	prop.block(Vector3(0,0,-0.14),Vector3(0.09,0.34,0.08),"d49b36")
	prop.block(Vector3(0,0,0.015),Vector3(0.06,0.07,0.31),"56342d")
	equipment=prop.attach(limbs[3],Vector3(0,-0.49,0))

func stride(length_m:float,dt:float)->void:
	phase+=length_m*4.2
	swing=move_toward(swing,0.53 if length_m>0.0001 else 0.0,dt*4)
	for i in 4:
		limbs[i].rotation.x=sin(phase)*swing*(1 if i in [0,3] else -1)
