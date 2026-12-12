extends RefCounted

const Plants=preload("res://plants.gd")
var plants:=Plants.new()
var definition:Dictionary
var distribution:=FastNoiseLite.new()
var relief:Array[FastNoiseLite]=[]

static func valid_landmarks(data:Dictionary,prefix:String,catalog:Dictionary)->bool:
	var chance:Variant=data.get(prefix+"landmark_chance",0)
	if typeof(chance) not in [TYPE_FLOAT,TYPE_INT] or chance<0 or chance>1: return false
	var pool:Variant=data.get(prefix+"landmarks",{})
	return Plants.valid(pool,catalog) and (chance==0 or not pool.is_empty())

static func valid(data:Variant,catalog:Dictionary=Plants.new().models)->bool:
	if not data is Dictionary or not data.has_all(["id","frequency","river_width","cliff","zones"]): return false
	if not data.id is String or data.id.is_empty() or not data.zones is Array or data.zones.is_empty(): return false
	if not data.cliff is String or not data.cliff.is_valid_html_color(): return false
	for field in ["frequency","river_width"]:
		if typeof(data[field]) not in [TYPE_FLOAT,TYPE_INT]: return false
	if data.frequency<=0 or data.river_width<0 or data.river_width>12: return false
	if not valid_landmarks(data,"water_",catalog): return false
	if not Plants.valid(data.get("water_prefabs",{}),catalog): return false
	var density:Variant=data.get("water_density",0)
	if typeof(density) not in [TYPE_FLOAT,TYPE_INT] or density<0 or density>1: return false
	if data.has("water_color") and (not data.water_color is String or not data.water_color.is_valid_html_color()): return false
	var previous:=-INF
	var names:={}
	for z in data.zones:
		if not z is Dictionary or not z.has_all(["id","at","height","relief","frequency","surface","prefabs","density"]): return false
		if not z.id is String or z.id.is_empty() or names.has(z.id): return false
		names[z.id]=true
		for field in ["at","height","relief","frequency","density"]:
			if typeof(z[field]) not in [TYPE_FLOAT,TYPE_INT]: return false
		if z.at<=previous or z.frequency<=0 or z.density<0 or z.density>1 or z.relief<0: return false
		if not valid_landmarks(z,"",catalog): return false
		if not Plants.valid(z.prefabs,catalog) or not z.get("flood",false) is bool: return false
		if not z.surface is Array or z.surface.is_empty(): return false
		for color in z.surface:
			if not color is String or not color.is_valid_html_color(): return false
		previous=z.at
	return true

static func read(path:String)->Variant:
	if not FileAccess.file_exists(path): return null
	return JSON.parse_string(FileAccess.get_file_as_string(path))

func _init(path:String,world_seed:int)->void:
	var data:Variant=read(path)
	# Upgrade single-plant profiles written before weighted pools.
	if data is Dictionary and data.get("zones") is Array:
		for entry in data.zones:
			if entry is Dictionary and not entry.has("prefabs") and entry.get("plant") is String:
				entry.prefabs={}
				if entry.plant!="none": entry.prefabs[entry.plant]=1
	if not valid(data,plants.models):
		push_warning("Invalid biome file %s. Using bundled forest."%path)
		data=read("res://forest.json")
	definition=data
	distribution.noise_type=FastNoiseLite.TYPE_PERLIN
	distribution.seed=world_seed^1789
	distribution.frequency=data.frequency
	distribution.fractal_octaves=3
	for zone in data.zones:
		var noise:=FastNoiseLite.new()
		noise.noise_type=FastNoiseLite.TYPE_PERLIN
		noise.seed=world_seed^hash(zone.id)
		noise.frequency=zone.frequency
		noise.fractal_octaves=3
		relief.append(noise)

# Neighbouring anchors share height influence. The dominant zone owns the surface.
func weights(x:int,z:int)->Vector3:
	var t:=distribution.get_noise_2d(x,z)
	var zones:Array=definition.zones
	for i in range(1,zones.size()):
		if t<=zones[i].at:
			return Vector3(i-1,i,smoothstep(zones[i-1].at,zones[i].at,t))
	return Vector3(zones.size()-1,zones.size()-1,0)

func zone_at(x:int,z:int)->Dictionary:
	var w:=weights(x,z)
	return definition.zones[int(w.x if w.z<0.5 else w.y)]

func elevation(i:int,x:int,z:int)->float:
	var zone:Dictionary=definition.zones[i]
	return zone.height+zone.relief*relief[i].get_noise_2d(x,z)

func height(x:int,z:int)->float:
	var w:=weights(x,z)
	return lerpf(elevation(int(w.x),x,z),elevation(int(w.y),x,z),w.z)
