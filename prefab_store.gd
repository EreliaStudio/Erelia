extends RefCounted
const Volume=preload("res://volume.gd")

const DIR:="user://prefabs"

static func valid_id(id:String)->bool:
	return id.is_valid_identifier() and id.length()<=64 and id==id.to_lower() and id not in ["con","aux","nul","prn","com1","lpt1"]

static func valid(data:Variant)->bool:
	if not data is Dictionary or not data.get("solid") is bool: return false
	if not data.get("random_yaw",false) is bool: return false
	if not data.get("blocks") is Array or data.blocks.is_empty() or data.blocks.size()>8192: return false
	var a:Variant=data.get("anchor",[0,0,0])
	if not a is Array or a.size()!=3: return false
	for n in a:
		if typeof(n) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(n): return false
	for b in data.blocks:
		if not b is Array or b.size() not in [7,9,10]: return false
		for i in 6:
			if typeof(b[i]) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(b[i]): return false
			if i>=3 and b[i]<=0: return false
		if b.size()==10 and (not b[9] is String or not valid_id(b[9])): return false
		if b.size()>=9:
			for i in [7,8]:
				if typeof(b[i]) not in [TYPE_FLOAT,TYPE_INT] or b[i]<0 or b[i]>3 or floorf(b[i])!=b[i]: return false
		if not b[6] is String or not b[6].is_valid_html_color(): return false
	return true

static func catalog()->Dictionary:
	var data:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://prefabs.json"))
	var dir:=ProjectSettings.globalize_path(DIR)
	if DirAccess.dir_exists_absolute(dir):
		for file in DirAccess.get_files_at(dir):
			var id:=file.get_basename()
			if not file.ends_with(".json") or not valid_id(id): continue
			var item:Variant=JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(file)))
			if valid(item): data[id]=item
			else: push_warning("Ignoring invalid prefab "+file)
	return data

static func save(id:String,data:Dictionary)->Error:
	if not valid_id(id) or not valid(data): return ERR_INVALID_DATA
	var err:=DirAccess.make_dir_recursive_absolute(DIR)
	if err!=OK: return err
	var path:=DIR.path_join(id+".json")
	var file:=FileAccess.open(path+".tmp",FileAccess.WRITE)
	if not file: return FileAccess.get_open_error()
	file.store_string(JSON.stringify(data,"  "))
	file.flush()
	err=file.get_error()
	file.close()
	if err!=OK: return err
	return DirAccess.rename_absolute(path+".tmp",path)

static func anchor(data:Dictionary)->Vector3:
	var a:Array=data.get("anchor",[0,0,0])
	return Vector3(a[0],a[1],a[2])

static func shape(b:Array)->int:
	return int(b[7]) if b.size()>7 else 0

static func turns(b:Array)->int:
	return int(b[8]) if b.size()>8 else 0

static func draw_shape(v:Volume,center:Vector3,size:Vector3,color:String,kind:int,rotation:int,voxel_id:="")->void:
	if voxel_id!="":
		v.voxel(voxel_id,center,size,rotation,color)
	elif kind==1:
		for i in 4:
			var h:=size.y*(i+1)/4.0
			var offset:=Vector3(0,(h-size.y)/2,size.z*(0.375-0.25*i))
			var at:=center+offset.rotated(Vector3.UP,rotation*PI/2)
			var extent:=Vector3(size.x,h,size.z/4)
			v.block(at,extent,color,false,63,rotation)
			var world_size:=extent.rotated(Vector3.UP,rotation*PI/2).abs()
			v.collisions.append(AABB(at-world_size/2,world_size))
	else:
		v.block(center,size,color,kind==2,63,rotation)
		if kind==3: v.collisions.append(AABB(center-size/2,size))
