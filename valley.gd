extends RefCounted

const Volume = preload("res://volume.gd")
const SIZE := 16
const BARS := [Vector2(3.2,3),Vector2(3.2,4),Vector2(-6,2)]
const NEIGHBORS := [Vector3i.FORWARD,Vector3i.BACK,Vector3i.LEFT,Vector3i.RIGHT,Vector3i.UP,Vector3i.DOWN]
enum {AIR, GRASS, EARTH, PATH, ROCK, BRIDGE, WATER, RAMP, STEPS, SLAB}
const COLORS := [[],["80ad4d","8db954","96bc59"],["946445","a26b47"],["e1b977","ddb16b","dfb677"],["928676","897e71","a69b88"],["a96a39","bc8146","cf9054"],["269da7","28a6ac","38b3b0"],["bdad93"],["cbbb9d"],["b8a892"]]
const Island=preload("res://island.gd")
var config:Dictionary
var world:Island
var chunks:Dictionary={}
var trees:Array[Vector2]=[]
var instances:Dictionary={}
var collision_cells:Dictionary={}
var owner_cells:Dictionary={}

func register_boxes(owner:Vector2i,boxes:Array)->void:
	var keys:={}
	for primitive in boxes:
		var bounds:AABB
		if primitive is AABB: bounds=primitive
		else: bounds=AABB(primitive[0],Vector3.ZERO).expand(primitive[1]).expand(primitive[2])
		for x in range(roundi(bounds.position.x),roundi(bounds.end.x)+1):
			for z in range(roundi(bounds.position.z),roundi(bounds.end.z)+1):
				var key:=Vector2i(x,z)
				keys[key]=true
				if not collision_cells.has(key): collision_cells[key]={}
				if not collision_cells[key].has(owner): collision_cells[key][owner]=[]
				collision_cells[key][owner].append(primitive)
	owner_cells[owner]=keys

func release_boxes(owner:Vector2i)->void:
	for key in owner_cells.get(owner,{}):
		collision_cells[key].erase(owner)
		if collision_cells[key].is_empty(): collision_cells.erase(key)
	owner_cells.erase(owner)

func prefab_floor(p:Vector2,current:float,terrain:float)->float:
	var key:=Vector2i(p.round())
	if not collision_cells.has(key): return terrain
	var top:=terrain
	var ceiling:=INF
	var crossings:={}
	for owner in collision_cells[key].values():
		for b in owner:
			if b is PackedVector3Array:
				var hit:Variant=Geometry3D.ray_intersects_triangle(Vector3(p.x,4096,p.y),Vector3.DOWN,b[0],b[1],b[2])
				if hit==null: continue
				var normal:Vector3=(b[1]-b[0]).cross(b[2]-b[0])
				var y:=snappedf(hit.y,0.0001)
				var bit:=1 if normal.y>0 else 2
				crossings[y]=int(crossings.get(y,0))|bit
				continue
			if p.x<b.position.x or p.x>=b.end.x or p.y<b.position.z or p.y>=b.end.z: continue
			if b.end.y<=current+0.501: top=maxf(top,b.end.y)
			else: ceiling=minf(ceiling,b.position.y)
	var heights:=crossings.keys()
	heights.sort()
	var bottom:=INF
	for y in heights:
		if crossings[y]==3: continue
		if crossings[y]==2:
			bottom=minf(bottom,y)
		else:
			if y<=current+0.501: top=maxf(top,y)
			else: ceiling=minf(ceiling,minf(bottom,y))
			bottom=INF
	ceiling=minf(ceiling,bottom)
	return -INF if top+1.8>ceiling else top

var pending:Dictionary={}
var host:Node3D
var radius:int

func _init(settings:Dictionary={})->void:
	config=JSON.parse_string(FileAccess.get_file_as_string("res://world.json")) if settings.is_empty() else settings.duplicate()
	world=Island.new(config)
	radius=clampi(config.radius,2,6)

# Each column stores occupied half-open Y spans, material and quarter turns.
func column(x:int,z:int)->Array:
	var heights:=world.profile(x,z)
	var h:=heights.x
	if h==Island.VOID: return []
	var kind:=GRASS
	var turns:=0
	if world.wet(x,z): kind=WATER
	elif absi(z)<=14 and absi(x)<=14:
		if (absi(x-1)<=1 and h==0) or (h==3 and absi(z)<=1): kind=PATH
		if z>=4 and z<=6 and x in [5,6,8]: kind=RAMP if x==8 else STEPS
		if x==10 and z>=4 and z<=9 and z%2==1: kind=SLAB
	elif h>0:
		for i in 4:
			var d:Vector2i= [Vector2i.DOWN,Vector2i.RIGHT,Vector2i.UP,Vector2i.LEFT][i]
			if world.profile(x+d.x,z+d.y).x==h-1:
				kind=RAMP
				turns=i
				break
	var spans: Array=[]
	if absi(x-18)<=1 and absi(z)<=11:
		spans.append(Vector4i(heights.y,0,ROCK,0))
		spans.append(Vector4i(5,h,GRASS,0))
	else:
		spans.append(Vector4i(heights.y,h,kind,turns))
	if absi(z)<=1 and x>=-5 and x<5: spans.append(Vector4i(2,3,BRIDGE,0))
	return spans

func sector(key:Vector2i)->Dictionary:
	var data:Dictionary={}
	for x in range(key.x*16,key.x*16+16):
		for z in range(key.y*16,key.y*16+16):
			data[Vector2i(x,z)]=column(x,z)
	return data

func spans_at(x:int,z:int)->Array:
	return chunks.get(Vector2i(x>>4,z>>4),{}).get(Vector2i(x,z),[])

func cell(x:int,y:int,z:int)->int:
	for span:Vector4i in spans_at(x,z):
		if y>=span.x and y<span.y: return span.z if y==span.y-1 else ROCK
	return AIR

func generate(reverse:=false)->void:
	var keys:Array[Vector2i]=[]
	for x in range(-2,2):
		for z in range(-2,2): keys.append(Vector2i(x,z))
	if reverse: keys.reverse()
	for key in keys: chunks[key]=sector(key)

func surface(span:Vector4i,delta:Vector2)->float:
	var f:=clampf(0.5-delta.rotated(span.w*PI/2).y,0,1)
	match span.z:
		RAMP: return span.y-1+f
		STEPS: return span.y-1+ceilf(f*4)*0.25
		SLAB: return span.y-0.5
		WATER: return -INF
	return span.y

func floor_at(p:Vector2,current:float)->float:
	var q:=Vector2i(p.round())
	var floor_height:=-INF
	for span:Vector4i in spans_at(q.x,q.y):
		var base:=span.x+(0.7 if span.z==BRIDGE else 0.0)
		if current+1.8>base: floor_height=surface(span,p-Vector2(q))
	return prefab_floor(p,current,floor_height)

func abyss(p:Vector2)->bool:
	var q:=Vector2i(p.round())
	return chunks.has(Vector2i(q.x>>4,q.y>>4)) and spans_at(q.x,q.y).is_empty()

func can_walk(p:Vector2,current:float)->bool:
	if abyss(p): return true
	if current>2.5 and p.x> -5.5 and p.x<4.5 and absf(p.y)>1.17 and absf(p.y)<1.6: return false
	if absf(floor_at(p,current)-current)>0.501: return false
	var q:=Vector2i(p.round())
	var layers:=spans_at(q.x,q.y)
	if not layers.is_empty() and layers[0].z==GRASS and world.zones.plants.solid(world.prefab(q.x,q.y,false)): return false
	for obstacle:Vector2 in BARS:
		if obstacle.distance_to(p)<0.66: return false
	for tree in trees:
		if tree.distance_to(p)<0.57: return false
	return true

func samples(p:Vector2,h:float)->Array:
	var result:=[]
	for d:Vector2 in [Vector2.ZERO,Vector2.UP,Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT]:
		result.append(floor_at(p.round()+d*0.499,h))
	return result

func cap(v:Volume,p:Vector2i,s:Vector4i)->void:
	var color:=world.shade(p.x,p.y,s.y) if s.z in [GRASS,RAMP,WATER] else str(COLORS[s.z][0])
	var c:=Vector3(p.x,s.y,p.y)
	if s.z in [GRASS,WATER]:
		var water:=s.z==WATER
		var id:=world.prefab(p.x,p.y,water)
		var facing:=world.zones.plants.facing(id,p.x,p.y,world.world_seed)
		world.zones.plants.draw(v,id,c-Vector3.UP*(0.2 if water else 0.0),1.0,facing)
	match s.z:
		STEPS:
			for i in 4:
				var h:=(i+1)*0.25
				v.block(c+Vector3(0,h/2-1,0.375-i*0.25),Vector3(1,h,0.25),color)
		BRIDGE:
			for i in 2: v.block(c+Vector3(-0.25+i*0.5,-0.15,0),Vector3(0.496,0.3,1),color)
		RAMP: v.block(c-Vector3.UP*0.5,Vector3.ONE,color,true,31,s.w)
		SLAB,WATER:
			var height:=0.5 if s.z==SLAB else 0.8
			v.block(c-Vector3.UP*(1-height/2),Vector3(1,height,1),color,false,31)
		_: v.block(c-Vector3.UP*0.5,Vector3.ONE,color,false,16)
	if s.z!=BRIDGE: v.block(Vector3(p.x,s.x+0.5,p.y),Vector3.ONE,"655974",false,32)

func wall(v:Volume,p:Vector2i,lo:int,hi:int,side:int)->void:
	if hi>lo: v.block(Vector3(p.x,(hi+lo)*0.5,p.y),Vector3(1,hi-lo,1),world.zones.definition.cliff,false,1<<side)

# Subtract solid neighbour spans, including those across sector boundaries.
func build(data:Dictionary)->Dictionary:
	var v:=Volume.new()
	var any:=false
	for p:Vector2i in data:
		for s:Vector4i in data[p]:
			any=true
			cap(v,p,s)
			if s.z==BRIDGE: continue
			var hi:=s.y-int(s.z>=WATER)
			for side in 4:
				var d:Vector3i=NEIGHBORS[side]
				var q:=p+Vector2i(d.x,d.z)
				var adjacent:Array=data[q] if data.has(q) else column(q.x,q.y)
				var lo:=s.x
				for n:Vector4i in adjacent:
					if n.z==BRIDGE: continue
					wall(v,p,lo,mini(hi,n.x),side)
					lo=maxi(lo,n.y-int(n.z>=WATER))
				wall(v,p,lo,hi,side)
	return {"arrays":v.surface.commit_to_arrays() if any else [],"boxes":v.collisions}

func install(key:Vector2i,result:Dictionary)->void:
	var arrays:Array=result.arrays
	register_boxes(key,result.boxes)
	if arrays.is_empty(): return
	var mesh:=ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var part:=MeshInstance3D.new()
	part.mesh=mesh
	part.material_override=Volume.material
	host.add_child(part)
	instances[key]=part

func render(parent:Node3D)->void:
	host=parent
	for key:Vector2i in chunks: install(key,build(chunks[key]))

func prepare(key:Vector2i,job:Dictionary)->void:
	var data:=sector(key)
	job.data=data
	job.arrays=build(data)

func desired(origins:Array,r:int)->Dictionary:
	var wanted:={}
	for origin:Vector2i in origins:
		for x in range(-r,r+1):
			for z in range(-r,r+1):
				var key:=origin+Vector2i(x,z)
				if absi(key.x*16+8)<=world.extent.x/2 and absi(key.y*16+8)<=world.extent.y/2:
					wanted[key]=mini(wanted.get(key,999),x*x+z*z)
	return wanted

func stream(origins:Array)->void:
	var wanted:=desired(origins,radius)
	var keep:=desired(origins,radius+1)
	for key in chunks.keys():
		if keep.has(key): continue
		release_boxes(key)
		chunks.erase(key)
		if instances.has(key):
			instances[key].queue_free()
			instances.erase(key)
	for key in pending.keys():
		var job:Dictionary=pending[key]
		if not WorkerThreadPool.is_task_completed(job.id): continue
		WorkerThreadPool.wait_for_task_completion(job.id)
		pending.erase(key)
		if wanted.has(key):
			chunks[key]=job.result.data
			install(key,job.result.arrays)
		break
	while pending.size()<2:
		var nearest:=999
		var next:=Vector2i.ZERO
		for k in wanted:
			if wanted[k]<nearest and not chunks.has(k) and not pending.has(k):
				nearest=wanted[k]
				next=k
		if nearest==999: break
		var job:={}
		pending[next]=job
		job.result={}
		job.id=WorkerThreadPool.add_task(prepare.bind(next,job.result))

func finish()->void:
	for job in pending.values(): WorkerThreadPool.wait_for_task_completion(job.id)
	pending.clear()
