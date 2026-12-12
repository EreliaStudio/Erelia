extends RefCounted

const DURATION:=16.0
var yaw:=0.0
var pitch:=-0.42

func orbit(camera:Camera3D,t:float)->void:
	var angle:=TAU*t+0.4
	var distance:=840.0+165*cos(angle*2.0-0.8)
	var altitude:=265.0+195*cos(angle*2.0-0.8)+73*sin(angle*3.0)
	camera.position=Vector3(distance*sin(angle),altitude,distance*cos(angle))
	camera.look_at(Vector3(0,-12,0))
	yaw=camera.rotation.y
	pitch=camera.rotation.x

func move(camera:Camera3D,axis:Vector2,dt:float)->void:
	var up:=float(Input.is_key_pressed(KEY_SPACE))-float(Input.is_key_pressed(KEY_CTRL))
	var speed:=220.0 if Input.is_key_pressed(KEY_SHIFT) else 52.0
	camera.rotation=Vector3(pitch,yaw,0)
	var direction:=camera.basis*Vector3(axis.x,0,axis.y)+Vector3.UP*up
	camera.position+=direction.limit_length()*speed*dt
