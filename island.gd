extends RefCounted

const VOID := -4096
var extent:Vector2i
var world_seed:int
var noise:=FastNoiseLite.new()

func _init(config:Dictionary)->void:
	extent=Vector2i(config.width,config.depth)
	world_seed=hash(Vector2i(config.seed,config.world_id))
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
	var ridge:=maxf(0,1.0-Vector2((p.x+0.40)*1.95,(p.y+0.26)*2.3).length())
	ridge=maxf(ridge,0.84-Vector2((p.x-0.47)*2.1,(p.y-0.18)*1.6).length())
	var rolling:=12+rough*22+12*noise.get_noise_2d(x*0.4,z*0.4)
	var h:=maxf(1,rolling+maxf(0,ridge)*(157+rough*96))
	h*=smoothstep(5,98,d)
	var level:=roundi(h)
	if d<6: level=0
	if absi(x)<=14 and absi(z)<=14:
		level=3 if x<=-6 or (x>=5 and z<=3) else 0
		if x>=5 and z>=4 and z<=6 and x in [5,6,8]: level=7-z
		if x==10 and z>=4 and z<=9: level=ceili((10-z)*0.5)
	if absi(x-18)<=1 and absi(z)<=16: level=0
	if absi(x-18)<=4 and absi(z)<=11: level=8
	return Vector2i(level,mini(-12,bottom))

func wet(x:int,z:int)->bool:
	return absf(x-creek(z)) < lerpf(2.0,6.0,smoothstep(16,80,absi(z)))

func shade(x:int,z:int,h:int)->String:
	var n:=noise.get_noise_2d(x*1.6+300,z*1.6)
	var variation:=hash(Vector2i(x,z))%3
	if wet(x,z): return ["269da7","28a6ac","38b3b0"][variation]
	if h>88+n*19: return ["e9f4f3","d4e5ef","fbf7f1"][variation]
	if h>58+n*18: return ["75808b","898c95","969a9e"][variation]
	if h>33: return ["789456","719a59","94aa52"][variation]
	if n>0.23: return ["428751","51904f","498945"][variation]
	if n< -0.28: return ["bbbf5c","b7b759","c2c760"][variation]
	return ["83b64f","91be54","85b04c"][variation]

func forest(x:int,z:int,h:int)->bool:
	return h<61 and noise.get_noise_2d(x*2+200,z*2)>0.04 and absf(x-creek(z))>9 and maxi(absi(x),absi(z))>21
