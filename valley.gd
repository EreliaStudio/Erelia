extends RefCounted

const Volume = preload("res://volume.gd")
const SIZE := 16
const BARS := [Vector2(3.2,3),Vector2(3.2,4),Vector2(-6,2)]
const NEIGHBORS := [Vector3i.FORWARD,Vector3i.BACK,Vector3i.LEFT,Vector3i.RIGHT,Vector3i.UP,Vector3i.DOWN]
enum {AIR, GRASS, EARTH, PATH, ROCK, BRIDGE, WATER, RAMP, STEPS, SLAB}
const COLORS := [[],["80ad4d","8db954","96bc59"],["946445","a26b47"],["e1b977","ddb16b","dfb677"],["928676","897e71","a69b88"],["a96a39","bc8146","cf9054"],["269da7","28a6ac","38b3b0"],["bdad93"],["cbbb9d"],["b8a892"]]
var chunks: Dictionary[Vector2i,PackedByteArray] = {}
var trees: Array[Vector2] = []

func index(x:int,y:int,z:int) -> int:
	return posmod(x,SIZE) + SIZE*(posmod(z,SIZE)+SIZE*(y+4))

func cell(x:int,y:int,z:int) -> int:
	if y < -4 or y >= 12: return AIR
	var key := Vector2i(x>>4,z>>4)
	if not chunks.has(key): return AIR
	return chunks[key][index(x,y,z)]

func generate(reverse:=false) -> void:
	var keys: Array[Vector2i] = []
	for x in range(-2,2):
		for z in range(-2,2):
			keys.append(Vector2i(x,z))
	if reverse: keys.reverse()
	for key in keys:
		var data := PackedByteArray()
		data.resize(SIZE*SIZE*SIZE)
		for x in range(key.x*SIZE,key.x*SIZE+SIZE):
			for z in range(key.y*SIZE,key.y*SIZE+SIZE):
				var river := x>=-4 and x<=-1
				var high := x<=-6 or (x>=5 and z<=3)
				var h := 3 if high else 0
				var edge := maxi(absi(x)-12,absi(z)-13)
				if edge>0 and not river:
					h = mini(10,h+floori(edge*(0.39+0.20*sin(x*0.49+z*0.31))+1.1))
				var road := (absi(x-1)<=1 and h==0) or (high and absi(z)<=1)
				for y in range(-4,h):
					var kind := ROCK if y<h-2 else EARTH
					if y==h-1: kind = PATH if road else GRASS
					if river: kind = WATER if y==-1 else ROCK
					data[index(x,y,z)] = kind
				if absi(z)<=1 and x>=-5 and x<5:
					data[index(x,2,z)] = BRIDGE
				if z>=4 and z<=6 and x in [5,6,8]:
					for y in range(6-z): data[index(x,y,z)] = ROCK
					data[index(x,6-z,z)] = RAMP if x==8 else STEPS
				if x==10 and z>=4 and z<=9:
					for y in range((10-z)/2): data[index(x,y,z)] = ROCK
					if z%2==1: data[index(x,(9-z)/2,z)] = SLAB
		chunks[key] = data

func paint(x:int,y:int,z:int,kind:int) -> String:
	var colors: Array = COLORS[kind]
	return colors[hash(Vector3i(x,y,z)) % colors.size()]

func render(parent:Node3D) -> void:
	for key:Vector2i in chunks:
		var v:=Volume.new()
		for x in range(key.x*SIZE,key.x*SIZE+SIZE):
			for z in range(key.y*SIZE,key.y*SIZE+SIZE):
				for y in range(-4,12):
					var kind:=cell(x,y,z)
					if kind==AIR: continue
					var color:=paint(x,y,z,kind)
					if kind==STEPS:
						for s in 4:
							var h:float=(s+1)*0.25
							v.block(Vector3(x,y+h/2,z+0.375-0.25*s),Vector3(1,h,0.25),color)
					elif kind==BRIDGE:
						for s in 2:
							v.block(Vector3(x-0.25+s*0.5,2.85,z),Vector3(0.496,0.3,1),color)
					elif kind==SLAB or kind==WATER:
						var height:=0.5 if kind==SLAB else 0.8
						v.block(Vector3(x,y+height/2,z),Vector3(1,height,1),color)
					else:
						var mask:=0
						for i in 6:
							var n:Vector3i=NEIGHBORS[i]
							var other:=cell(x+n.x,y+n.y,z+n.z)
							if other==AIR or other>=BRIDGE: mask |= 1<<i
						if mask: v.block(Vector3(x,y+0.5,z),Vector3.ONE,color,kind==RAMP,mask)
		v.attach(parent)

# Resolve a reachable surface at the current elevation, including stacked cells.
func floor_at(p:Vector2, current:float) -> float:
	var x:=roundi(p.x)
	var z:=roundi(p.y)
	for y in range(11,-5,-1):
		var kind:=cell(x,y,z)
		if kind==AIR: continue
		if kind==BRIDGE and current<1.0: continue
		if kind==WATER: return -INF
		var f:=clampf(z+0.5-p.y,0,1)
		if kind==RAMP: return y+f
		if kind==STEPS: return y+ceilf(f*4)*0.25
		if kind==SLAB: return y+0.5
		return y+1.0
	return -INF

func can_walk(p:Vector2, current:float) -> bool:
	if maxf(absf(p.x),absf(p.y))>14: return false
	if current>2.5 and p.x> -5.5 and p.x<4.5 and absf(p.y)>1.17: return false
	if absf(floor_at(p,current)-current)>0.501: return false
	for obstacle:Vector2 in BARS:
		if obstacle.distance_to(p)<0.66: return false
	for tree in trees:
		if tree.distance_to(p)<0.57: return false
	return true
