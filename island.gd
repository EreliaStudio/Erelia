extends RefCounted

const VOID := -4096
const Zones=preload("res://zones.gd")
var zones:Zones
var extent:Vector2i
var world_seed:int
var noise:=FastNoiseLite.new()

func _init(config:Dictionary)->void:
	extent=Vector2i(config.width,config.depth)
	world_seed=hash(Vector2i(config.seed,config.world_id))
	var path:="res://%s.json"%config.get("biome","forest")
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--biome="): path="res://%s.json"%arg.trim_prefix("--biome=")
		if arg.begins_with("--profile="): path=arg.trim_prefix("--profile=")
	zones=Zones.new(path,world_seed)
	noise.seed=world_seed
	noise.frequency=0.005
	noise.fractal_octaves=4

func creek(z:float)->float:
	return -2.5+smoothstep(16,100,absf(z))*(38*sin(z*0.024)+26*sin(z*0.042))

# Top and lower surface in metres. Points outside the island have no support.
func profile(x:int,z:int)->Vector2i:
	var p:=Vector2(x,z)*2.0/Vector2(extent)
	var r:=p.length()
	var rough:=noise.get_noise_2d(x,z)
	var inside:=0.85-r+rough*0.16+0.055*sin(7*p.angle())
	if r>=0.996 or inside<0: return Vector2i(VOID,VOID)
	var bottom:=-floori(22+inside*146+noise.get_noise_2d(x*2+71,z*2)*28+rough*22)
	var d:=absf(x-creek(z))
	var h:=zones.height(x,z)
	# Keep the demonstration crossing, then transition into the procedural region.
	var width:=river_width(z)
	if width>0: h*=smoothstep(width,width+36,d)
	h*=smoothstep(16,54,maxi(absi(x),absi(z)))
	var level:=maxi(0,roundi(h))
	if absi(x)<=14 and absi(z)<=14:
		level=3 if x<=-6 or (x>=5 and z<=3) else 0
		if x>=5 and z>=4 and z<=6 and x in [5,6,8]: level=7-z
		if x==10 and z>=4 and z<=9: level=ceili((10-z)*0.5)
	if absi(x-18)<=1 and absi(z)<=16: level=0
	if absi(x-18)<=4 and absi(z)<=11: level=8
	return Vector2i(level,mini(-12,bottom))

func river_width(z:int)->float:
	return lerpf(2,zones.definition.river_width,smoothstep(16,80,absi(z)))

func wet(x:int,z:int)->bool:
	if absf(x-creek(z))<river_width(z): return true
	if maxi(absi(x),absi(z))<54: return false
	return zones.zone_at(x,z).get("flood",false) and zones.height(x,z)<=0

func shade(x:int,z:int,_h:int)->String:
	var palette:Array=zones.zone_at(x,z).surface
	if wet(x,z) and zones.definition.has("water_color"): return zones.definition.water_color
	if wet(x,z): palette=["269da7","28a6ac","38b3b0"]
	return palette[hash(Vector2i(x,z))%palette.size()]

func prefab(x:int,z:int,water:bool,area:=1)->String:
	# Leave the crossing, bridge and test paths clear.
	if absi(z)<=2 and absi(x)<=24: return ""
	if absi(z)<=24 and x>=0 and x<=3: return ""
	if x>=4 and x<=11 and z>=3 and z<=14: return ""
	var zone:=zones.definition if water else zones.zone_at(x,z)
	var density:float=zone.get("water_density",0) if water else zone.density
	var key:=Vector3i(x,z,world_seed)
	var roll:=hash(key)/4294967296.0
	if roll>=1.0-pow(1.0-density,area): return ""
	var pool:Dictionary=zone.water_prefabs if water else zone.prefabs
	return Zones.Plants.choose(pool,hash(Vector3i(z,world_seed^7491,x))/4294967296.0)
