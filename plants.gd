extends RefCounted

const Volume=preload("res://volume.gd")
var models:Dictionary={}

func _init()->void:
	var catalog:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://prefabs.json"))
	for id in catalog:
		var model:Dictionary=catalog[id]
		var blocks:=[]
		for b in model.blocks:
			blocks.append([Vector3(b[0],b[1],b[2]),Vector3(b[3],b[4],b[5]),b[6]])
		models[id]={"solid":model.solid,"blocks":blocks}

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

func draw(v:Volume,id:String,at:Vector3,s:float)->void:
	if id=="": return
	for block in models[id].blocks:
		v.block(at+block[0]*s,block[1]*s,block[2])
