extends RefCounted
const Poly=preload("res://poly.gd")
const LEGACY:="user://polygon_library.json"
const FILE:="user://voxel_slots.json"
const Slots=preload("res://surface_slots.gd")
static var materials:Dictionary={}
static var resolved:Dictionary={}
const SHEET:="user://sprites.png"
static var shapes:Dictionary={}
static var voxels:Dictionary={}
static var atlas:Image
static var texture:ImageTexture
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
			for i in 4:
				var c:=Color(["ac6737","445564","633735","efb43e"][i])
				var stripe:=0.28 if i%2==0 and x%8==0 else 0.0
				atlas.set_pixel(112+x,i*16+y,c.darkened(stripe+(1.0-shade)))
	if FileAccess.file_exists(SHEET):
		var saved:=Image.load_from_file(SHEET)
		if saved and saved.get_size()==atlas.get_size():
			saved.convert(Image.FORMAT_RGBA8)
			atlas=saved
	texture=ImageTexture.create_from_image(atlas)
	if FileAccess.file_exists(IMPORT_PATH): imported=read_sheet(IMPORT_PATH)
	rebuild_texture()
	var examples:=Poly.examples()
	var slab:=Poly.empty()
	Poly.box(slab,Vector3.ZERO,Vector3(1,0.5,1))
	examples.slab=slab
	var tiles:={"neutral":0,"wood":1,"stone":2,"grass":3,"sand":4,"end_grain":6,"oak":7,"iron":15,"walnut":23,"brass":31}
	for name in tiles: materials[name]=Slots.material(tiles[name])
	for id in examples:
		var mesh:Dictionary=examples[id]
		var surfaces:=Slots.defaults(mesh)
		shapes[id]={"visual":mesh,"collision":mesh.duplicate(true),"surfaces":surfaces}
		var name:String={"cube":"brick","stairs":"stone_stairs"}.get(id,id)
		voxels[name]={"shape":id,"slots":Slots.bindings(surfaces,{},"wood" if id in ["cube","window"] else "stone")}
	install_barrels()
	voxels.canvas_block={"shape":"cube","slots":Slots.bindings(shapes.cube.surfaces,{},"neutral")}
	for id in ["oak","walnut","grass","sand","stone"]:
		voxels[id+"_block"]={"shape":"cube","slots":Slots.bindings(shapes.cube.surfaces,{},id)}
	var path:=FILE if FileAccess.file_exists(FILE) else LEGACY
	if FileAccess.file_exists(path):
		var data:Variant=JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary and data.get("shapes") is Dictionary and data.get("voxels") is Dictionary:
			if path==LEGACY:
				data=Slots.migrate(data,materials.duplicate(true))
				# Keep legacy IDs for prefab references and isolate the new examples.
				if data.shapes.has("barrel"):
					var sample:="slotted_barrel"
					while data.shapes.has(sample) or data.voxels.has(sample): sample+="_copy"
					shapes[sample]=shapes.barrel
					voxels[sample]=voxels.barrel.duplicate(true)
					voxels[sample].shape=sample
					voxels.brass_barrel.shape=sample
			load_records(data)
	rebuild_bindings()

static func install_barrels()->void:
	var m:=Poly.revolve([[0,0.39],[0.12,0.44],[0.20,0.47],[0.5,0.5],[0.8,0.47],[0.88,0.44],[1,0.39]],12)
	var surfaces:=Slots.defaults(m)
	for i in surfaces.size():
		var f:Array=m.faces[i]
		if f.size()==4:
			surfaces[i].slot="hoops" if i/12 in [1,4] else "body"
			for j in 4: surfaces[i].uv[j]=[float(j>=2),1-Poly.vertex(m,f[j]).y]
		else:
			for j in 3:
				var p:=Poly.vertex(m,f[j])
				surfaces[i].uv[j]=[p.x,p.z]
	shapes.barrel={"visual":m,"collision":m.duplicate(true),"surfaces":surfaces}
	voxels.barrel={"shape":"barrel","slots":{"body":"oak","top":"end_grain","bottom":"end_grain","hoops":"iron"}}
	voxels.brass_barrel={"shape":"barrel","slots":{"body":"walnut","top":"walnut","bottom":"walnut","hoops":"brass"}}

static func load_records(data:Dictionary)->void:
	if data.get("materials") is Dictionary:
		for id in data.materials:
			if Slots.valid_material(data.materials[id]): materials[id]=data.materials[id]
	for id in data.shapes:
		var item:Variant=data.shapes[id]
		if item is Dictionary and Poly.valid(item.get("visual")) and Poly.valid(item.get("collision")) and Slots.valid(item.visual,item.get("surfaces")): shapes[id]=item
	for id in data.voxels:
		var spec:Variant=data.voxels[id]
		if not spec is Dictionary or not shapes.has(spec.get("shape")) or not spec.get("slots") is Dictionary: continue
		var assignments:=Slots.bindings(shapes[spec.shape].surfaces,spec.slots)
		if assignments!=spec.slots: continue
		var ok:=true
		for mat in assignments.values():
			if not mat is String or not materials.has(mat): ok=false
		if ok: voxels[id]={"shape":spec.shape,"slots":assignments}

static func rebuild_bindings()->void:
	resolved.clear()
	for id in voxels:
		var spec:Dictionary=voxels[id]
		var surfaces:Array=shapes[spec.shape].surfaces
		spec.slots=Slots.bindings(surfaces,spec.slots)
		resolved[id]=Slots.resolve(surfaces,spec.slots,materials)

static func save()->Error:
	rebuild_bindings()
	var file:=FileAccess.open(FILE+".tmp",FileAccess.WRITE)
	if not file: return FileAccess.get_open_error()
	file.store_string(JSON.stringify({"version":2,"shapes":shapes,"voxels":voxels,"materials":materials}))
	file.flush()
	var error:=file.get_error()
	file.close()
	if error!=OK: return error
	return DirAccess.rename_absolute(FILE+".tmp",FILE)

static func tile_pos(id:int)->Vector2i:
	return Vector2i(id%8,id/8)*16

# Keep the original painted palette in a reserved strip. Fixed dimensions
# preserve existing chunk UVs when the imported image changes size.
const IMPORT_PATH:="user://voxel_sheet.png"
const GPU_SIZE:=Vector2i(2048,2176)
static var imported:Image
static var imported_texture:ImageTexture
static var gpu_texture:ImageTexture

static func rebuild_texture()->void:
	var packed:=Image.create(GPU_SIZE.x,GPU_SIZE.y,false,Image.FORMAT_RGBA8)
	packed.blit_rect(atlas,Rect2i(Vector2i.ZERO,atlas.get_size()),Vector2i.ZERO)
	if imported:
		packed.blit_rect(imported,Rect2i(Vector2i.ZERO,imported.get_size()),Vector2i(0,128))
		imported_texture=ImageTexture.create_from_image(imported)
	if gpu_texture: gpu_texture.update(packed)
	else: gpu_texture=ImageTexture.create_from_image(packed)

static func read_sheet(path:String)->Image:
	if path.get_extension().to_lower()!="png": return null
	var file:=FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length()<33: return null
	file.big_endian=true
	file.seek(16)
	var width:=file.get_32()
	var height:=file.get_32()
	if width<1 or height<1 or width>2048 or height>2048: return null
	var image:=Image.load_from_file(path)
	if not image or image.is_empty(): return null
	image.convert(Image.FORMAT_RGBA8)
	return image

static func install_sheet(image:Image)->Error:
	if not image or image.is_empty() or image.get_width()>2048 or image.get_height()>2048: return ERR_INVALID_DATA
	var tmp:=IMPORT_PATH+".tmp"
	var error:=image.save_png(tmp)
	if error!=OK: return error
	error=DirAccess.rename_absolute(tmp,IMPORT_PATH)
	if error!=OK: return error
	imported=image
	rebuild_texture()
	return OK

static func texture_uv(index:int,uv:Vector2)->Vector2:
	if index<0 and imported:
		var extent:=Vector2(imported.get_size())-Vector2.ONE
		return (Vector2(0.5,128.5)+uv*extent)/Vector2(GPU_SIZE)
	return (Vector2(tile_pos(maxi(0,index)))+uv*15.0+Vector2.ONE*0.5)/Vector2(GPU_SIZE)
