extends RefCounted

const FILE:="user://voxels.json"
const SHEET:="user://sprites.png"
const N:=16
const TILE:=16
static var shapes:Dictionary={}
static var voxels:Dictionary={}
static var atlas:Image
static var texture:ImageTexture
static var geometry:Dictionary={}

# Constructive stamp in local sixteenth-metre units. The Y axis is vertical.
static func stamp(cells:Dictionary,lo:Vector3i,span:Vector3i,round_section:bool,top_ratio:float,subtract:bool)->void:
	for y in span.y:
		var factor:=lerpf(1,top_ratio,(y+0.5)/span.y)
		for z in span.z:
			for x in span.x:
				var p:=lo+Vector3i(x,y,z)
				if p[p.min_axis_index()]<0 or p[p.max_axis_index()]>=16: continue
				var d:=Vector2((x+0.5)/span.x,(z+0.5)/span.z)*2-Vector2.ONE
				if round_section and d.length()>factor: continue
				var k:=p.x+p.z*16+p.y*256
				if subtract: cells.erase(k)
				else: cells[k]=true

static func examples()->void:
	var barrel:={}
	for layer in [[1,0,14,2],[0,2,16,2],[1,4,14,1],[0,5,16,6],[1,11,14,1],[0,12,16,2],[1,14,14,2]]:
		stamp(barrel,Vector3i(layer[0],layer[1],layer[0]),Vector3i(layer[2],layer[3],layer[2]),true,1,false)
	var base:={}
	stamp(base,Vector3i.ZERO,Vector3i(16,3,16),false,1,false)
	stamp(base,Vector3i(0,3,0),Vector3i(16,6,16),true,0.6,false)
	stamp(base,Vector3i(3,9,3),Vector3i(10,7,10),true,1,false)
	var shaft:={}
	stamp(shaft,Vector3i(3,0,3),Vector3i(10,16,10),true,1,false)
	var window:={}
	stamp(window,Vector3i(0,0,5),Vector3i(16,16,6),false,1,false)
	stamp(window,Vector3i(2,2,5),Vector3i(12,12,6),false,1,true)
	stamp(window,Vector3i(7,2,7),Vector3i(2,12,2),false,1,false)
	stamp(window,Vector3i(2,7,7),Vector3i(12,2,2),false,1,false)
	for pair in [["column_base",base,2],["column",shaft,2],["barrel",barrel,1],["window",window,1]]:
		shapes[pair[0]]={"visual":pair[1].keys(),"collision":pair[1].keys()}
		voxels[pair[0]]={"shape":pair[0],"faces":[pair[2],pair[2],pair[2],pair[2],pair[2],pair[2]]}

	voxels.barrel.faces=[5,5,5,5,6,6]

static func initialize()->void:
	if atlas: return
	atlas=Image.create(128,128,false,Image.FORMAT_RGBA8)
	atlas.fill(Color.WHITE)
	for y in 16:
		for x in 16:
			var shade:=0.88+0.12*(hash(Vector2i(x,y))%17)/16.0
			atlas.set_pixel(x,y,Color(shade,shade,shade))
			for i in range(1,5):
				var color:=Color(["bc7944","8298a7","66a15b","e9ba62"][i-1])
				if y%8==0 or (x+8*(y/8))%16==0: color=color.darkened(0.35)
				atlas.set_pixel(i*16+x,y,color.darkened(1-shade))
			var wood:=Color("ad6532").darkened((x%4)*0.043+(1-shade))
			if x%4==0: wood=Color("734021")
			if y in [2,3,12,13]: wood=Color("586775") if y in [2,12] else Color("37454f")
			atlas.set_pixel(80+x,y,wood)
			var r:=Vector2(x-7.5,y-7.5).length()
			atlas.set_pixel(96+x,y,Color("d19a54").darkened(0.19 if int(r)%3==0 else 0.04))
	if FileAccess.file_exists(SHEET):
		var saved:=Image.load_from_file(SHEET)
		if saved and saved.get_size()==atlas.get_size():
			saved.convert(Image.FORMAT_RGBA8)
			atlas=saved
	texture=ImageTexture.create_from_image(atlas)
	var stair:=[]
	for i in 4096:
		if i/256<16-4*((i/16%16)/4): stair.append(i)
	shapes={"cube":{"visual":range(4096),"collision":range(4096)},"stairs":{"visual":stair,"collision":stair.duplicate()}}
	voxels={"brick":{"shape":"cube","faces":[1,1,1,1,1,1]},"stone_stairs":{"shape":"stairs","faces":[2,2,2,2,4,2]}}
	examples()
	if FileAccess.file_exists(FILE):
		var data:Variant=JSON.parse_string(FileAccess.get_file_as_string(FILE))
		if data is Dictionary and data.get("shapes") is Dictionary and data.get("voxels") is Dictionary:
			for id in data.shapes:
				var entry:Variant=data.shapes[id]
				if not entry is Dictionary: continue
				var layers:={}
				for key in ["visual","collision"]:
					if not entry.get(key) is Array: continue
					var cells:=[]
					var used:={}
					for n in entry[key]:
						if typeof(n) in [TYPE_INT,TYPE_FLOAT] and n>=0 and n<4096 and not used.has(int(n)):
							cells.append(int(n))
							used[int(n)]=true
					layers[key]=cells
				if layers.size()==2 and not layers.visual.is_empty(): shapes[id]=layers
			for id in data.voxels:
				var item:Variant=data.voxels[id]
				if not item is Dictionary or not shapes.has(item.get("shape")): continue
				if not item.get("faces") is Array or item.faces.size()!=6: continue
				var faces:=[]
				for n in item.faces:
					if typeof(n) in [TYPE_INT,TYPE_FLOAT] and n>=0 and n<256: faces.append(int(n))
				if faces.size()==6: voxels[id]={"shape":item.shape,"faces":faces}
	for id in shapes: bake(id)

static func save()->Error:
	var file:=FileAccess.open(FILE+".tmp",FileAccess.WRITE)
	if not file: return FileAccess.get_open_error()
	file.store_string(JSON.stringify({"shapes":shapes,"voxels":voxels}))
	file.flush()
	var error:=file.get_error()
	file.close()
	if error!=OK: return error
	return DirAccess.rename_absolute(FILE+".tmp",FILE)

# Pack equal neighbouring cells into cuboids before chunk generation.
static func boxes(cells:Array)->Array:
	var remaining:={}
	for cell in cells: remaining[int(cell)]=true
	var result:=[]
	for i in 4096:
		if not remaining.has(i): continue
		var start:=Vector3i(i%16,i/256,i/16%16)
		var count:=Vector3i.ONE
		for axis in [0,2,1]:
			while start[axis]+count[axis]<16:
				var end:=count
				end[axis]+=1
				var full:=true
				for y in end.y:
					for z in end.z:
						for x in end.x:
							if not remaining.has(i+x+16*z+256*y): full=false
				if not full: break
				count=end
		for y in count.y:
			for z in count.z:
				for x in count.x: remaining.erase(i+x+16*z+256*y)
		result.append(AABB(Vector3(start)/16.0-Vector3.ONE*0.5,Vector3(count)/16.0))
	return result

static func bake(id:String)->void:
	geometry[id]={"visual":boxes(shapes[id].visual),"collision":boxes(shapes[id].collision)}

static func tile_pos(id:int)->Vector2i:
	return Vector2i(id%8,id/8)*16
