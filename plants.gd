extends RefCounted

const Store=preload("res://prefab_store.gd")
const Volume=preload("res://volume.gd")
var models:Dictionary={}

func _init()->void:
	var catalog:=preload("res://prefab_store.gd").catalog()
	for id in catalog:
		var model:Dictionary=catalog[id]
		var anchor:=preload("res://prefab_store.gd").anchor(model)
		var blocks:=[]
		for b in model.blocks:
			blocks.append([Vector3(b[0],b[1],b[2])-anchor,Vector3(b[3],b[4],b[5]),b[6],Store.shape(b),Store.turns(b),b[9] if b.size()==10 else ""])
		models[id]={"random_yaw":model.get("random_yaw",false),"solid":model.solid,"blocks":blocks}

static func valid(pool:Variant,catalog:Dictionary)->bool:
	if not pool is Dictionary: return false
	for id in pool:
		if not catalog.has(id) or typeof(pool[id]) not in [TYPE_INT,TYPE_FLOAT] or pool[id]<=0: return false
	return true

static func choose(pool:Dictionary,roll:float)->String:
	var total:=0.0
	for weight in pool.values(): total+=weight
	var target:=roll*total
	for id in pool:
		target-=pool[id]
		if target<0: return id
	return ""

func solid(id:String)->bool:
	return id!="" and models[id].solid

func facing(id:String,x:int,z:int,world_seed:int)->int:
	if id=="" or not models[id].random_yaw: return 0
	return hash(Vector3i(x,world_seed^1397,z))%4

func draw(v:Volume,id:String,at:Vector3,s:float,rotation:=0)->void:
	if id=="": return
	for block in models[id].blocks:
		var offset:Vector3=block[0]
		Store.draw_shape(v,at+offset.rotated(Vector3.UP,rotation*PI/2)*s,block[1]*s,block[2],block[3],(block[4]+rotation)%4,block[5])
