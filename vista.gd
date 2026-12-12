extends RefCounted

const Island=preload("res://island.gd")
const Volume=preload("res://volume.gd")
const STRIDE:=8
const DELTAS:=[Vector2i.UP,Vector2i.DOWN,Vector2i.LEFT,Vector2i.RIGHT]
var cliff:String
var rng:=RandomNumberGenerator.new()
var v:=Volume.new()

func build(world:Island)->ArrayMesh:
	cliff=world.zones.definition.cliff
	rng.seed=world.world_seed
	var heights:Dictionary[Vector2i,Vector2i]={}
	for x in range(-world.extent.x/2,world.extent.x/2,STRIDE):
		for z in range(-world.extent.y/2,world.extent.y/2,STRIDE):
			var profile:=world.profile(x,z)
			if profile.x!=Island.VOID: heights[Vector2i(x,z)]=profile
	for pos:Vector2i in heights:
		var y:=heights[pos].x
		var base:=heights[pos].y
		var x:=pos.x
		var z:=pos.y
		var color:=world.shade(x,z,y)
		var water:=world.wet(x,z)
		v.block(Vector3(x,y-1,z),Vector3(STRIDE,2,STRIDE),color,false,16)
		v.block(Vector3(x,base+1,z),Vector3(STRIDE,2,STRIDE),"404259",false,32)
		for side in 4:
			var adjacent:Vector2i=pos+DELTAS[side]*STRIDE
			if not heights.has(adjacent):
				wall(x,z,y,base,side,color,water)
			else:
				var other:=heights[adjacent]
				if other.x<y: wall(x,z,y,other.x,side,color,false)
				if other.y>base: strip(x,z,other.y,base,side,"55516a")
		var kind:=world.prefab(x,z,water,10)
		if kind!="":
			var facing:=world.zones.plants.facing(kind,x,z,world.world_seed)
			var scale:=1.0 if world.landmarks.has(pos) else rng.randf_range(1.7,2.8)
			world.zones.plants.draw(v,kind,Vector3(x,y,z),scale,facing)
	# Low clouds are decorative and never enter the navigation data.
	for i in 105:
		var angle:=rng.randf()*TAU
		var center:=Vector3(cos(angle),0,sin(angle))*rng.randf_range(490,1200)
		center.y=rng.randf_range(-310,-135)
		for j in 4:
			v.block(center+Vector3(rng.randf_range(-60,60),j*6,rng.randf_range(-30,30)),Vector3(110-j*14,12,52),"d9e8f4")
	return v.surface.commit()

func strip(x:int,z:int,top:int,bottom:int,side:int,color:String)->void:
	if top>bottom:
		v.block(Vector3(x,(top+bottom)*0.5,z),Vector3(STRIDE,top-bottom,STRIDE),color,false,1<<side)

func wall(x:int,z:int,top:int,bottom:int,side:int,color:String,water:bool)->void:
	if water:
		strip(x,z,top,bottom,side,"48c8d3")
		return
	strip(x,z,top,maxi(top-3,bottom),side,color)
	strip(x,z,top-3,maxi(top-11,bottom),side,cliff)
	strip(x,z,top-11,maxi(top-27,bottom),side,"847571")
	strip(x,z,top-27,bottom,side,"59566b")
